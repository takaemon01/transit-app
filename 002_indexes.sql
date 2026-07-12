// Package api は、フロントエンドから呼ばれるHTTP APIをまとめたもの。
package api

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"net/http"
	"strconv"
	"strings"

	"transit-backend/internal/raptor"
	"transit-backend/internal/store"
)

type Server struct {
	Store *store.Store
	DB    *sql.DB
}

func NewServer(st *store.Store, db *sql.DB) *Server {
	return &Server{Store: st, DB: db}
}

func withCORS(h http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Access-Control-Allow-Origin", "*")
		w.Header().Set("Access-Control-Allow-Methods", "GET, OPTIONS")
		w.Header().Set("Access-Control-Allow-Headers", "Content-Type")
		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusOK)
			return
		}
		h(w, r)
	}
}

func (s *Server) Routes() *http.ServeMux {
	mux := http.NewServeMux()
	mux.HandleFunc("/api/health", withCORS(s.handleHealth))
	mux.HandleFunc("/api/stops", withCORS(s.handleStops))
	mux.HandleFunc("/api/routes", withCORS(s.handleRoutes))
	mux.HandleFunc("/api/search", withCORS(s.handleSearch))
	mux.HandleFunc("/api/reload", withCORS(s.handleReload))
	return mux
}

func writeJSON(w http.ResponseWriter, status int, payload interface{}) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

func (s *Server) handleHealth(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
}

// handleReload はDBを読み直してメモリ上のデータを更新する
// (ingest/gtfs_ingest.py で新しいデータを入れた後に叩く想定)。
func (s *Server) handleReload(w http.ResponseWriter, r *http.Request) {
	if err := s.Store.Load(); err != nil {
		writeJSON(w, http.StatusInternalServerError, map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"status": "reloaded"})
}

type stopDTO struct {
	ID              string  `json:"stop_id"`
	NameJa          string  `json:"name_ja"`
	NameEn          string  `json:"name_en"`
	Lat             float64 `json:"lat"`
	Lng             float64 `json:"lng"`
	ICCardSupported bool    `json:"ic_card_supported"`
}

func (s *Server) handleStops(w http.ResponseWriter, r *http.Request) {
	data := s.Store.Data
	out := make([]stopDTO, 0, len(data.Stops))
	for id, st := range data.Stops {
		out = append(out, stopDTO{
			ID:              id,
			NameJa:          nameOrFallback(st.Names, "ja", id),
			NameEn:          nameOrFallback(st.Names, "en", id),
			Lat:             st.Lat,
			Lng:             st.Lng,
			ICCardSupported: st.ICCardSupported,
		})
	}
	writeJSON(w, http.StatusOK, out)
}

func nameOrFallback(names map[string]raptor.NameInfo, lang, fallback string) string {
	if n, ok := names[lang]; ok && n.Name != "" {
		return n.Name
	}
	return fallback
}

type routeDTO struct {
	ID    string `json:"route_id"`
	Name  string `json:"name"`
	Color string `json:"color"`
}

func (s *Server) handleRoutes(w http.ResponseWriter, r *http.Request) {
	data := s.Store.Data
	out := make([]routeDTO, 0, len(data.RouteMeta))
	for id, meta := range data.RouteMeta {
		out = append(out, routeDTO{ID: id, Name: meta.ShortName, Color: meta.Color})
	}
	writeJSON(w, http.StatusOK, out)
}

type legDTO struct {
	RouteID       string `json:"route_id"`
	RouteName     string `json:"route_name"`
	RouteColor    string `json:"route_color"`
	IsWalk        bool   `json:"is_walk"`
	FromStopID    string `json:"from_stop_id"`
	FromStopName  string `json:"from_stop_name"`
	ToStopID      string `json:"to_stop_id"`
	ToStopName    string `json:"to_stop_name"`
	DepartureTime string `json:"departure_time"`
	ArrivalTime   string `json:"arrival_time"`
	DelayMinutes  int    `json:"delay_minutes,omitempty"`
	Status        string `json:"status,omitempty"`
}

type tabDTO struct {
	Label         string   `json:"label"`
	ArrivalTime   string   `json:"arrival_time"`
	TransferCount int      `json:"transfer_count"`
	FareKnown     bool     `json:"fare_known"`
	FareCurrency  string   `json:"fare_currency,omitempty"`
	FareTotal     float64  `json:"fare_total,omitempty"`
	Legs          []legDTO `json:"legs"`
}

// handleSearch: GET /api/search?from=STOP_ID&to=STOP_ID&time=HH:MM
func (s *Server) handleSearch(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	from := q.Get("from")
	to := q.Get("to")
	timeStr := q.Get("time")

	if from == "" || to == "" || timeStr == "" {
		writeJSON(w, http.StatusBadRequest, map[string]string{
			"error": "from, to, time(HH:MM) はすべて必須です",
		})
		return
	}

	departSecs, err := parseHHMM(timeStr)
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "time は HH:MM 形式で指定してください"})
		return
	}

	data := s.Store.Data
	if _, ok := data.Stops[from]; !ok {
		writeJSON(w, http.StatusNotFound, map[string]string{"error": fmt.Sprintf("stop not found: %s", from)})
		return
	}
	if _, ok := data.Stops[to]; !ok {
		writeJSON(w, http.StatusNotFound, map[string]string{"error": fmt.Sprintf("stop not found: %s", to)})
		return
	}

	results := raptor.Search(data, from, to, departSecs, 4)
	tabs := raptor.BuildFourTabs(data, results)
	delays := s.fetchDelays()

	out := map[string]*tabDTO{}
	for label, tab := range tabs {
		out[label] = toTabDTO(data, tab, delays)
	}

	writeJSON(w, http.StatusOK, map[string]interface{}{
		"from": from, "to": to, "requested_time": timeStr,
		"tabs": out,
	})
}

type delayKey struct {
	tripID string
	stopID string
}

func (s *Server) fetchDelays() map[delayKey]struct {
	Delay  int
	Status string
} {
	out := map[delayKey]struct {
		Delay  int
		Status string
	}{}
	if s.DB == nil {
		return out
	}
	rows, err := s.DB.Query(`SELECT trip_id, stop_id, delay_secs, status FROM realtime_status`)
	if err != nil {
		return out
	}
	defer rows.Close()
	for rows.Next() {
		var tripID, stopID, status string
		var delay int
		if err := rows.Scan(&tripID, &stopID, &delay, &status); err != nil {
			continue
		}
		out[delayKey{tripID, stopID}] = struct {
			Delay  int
			Status string
		}{delay, status}
	}
	return out
}

func toTabDTO(data *raptor.Data, tab *raptor.TabResult, delays map[delayKey]struct {
	Delay  int
	Status string
}) *tabDTO {
	legs := make([]legDTO, 0, len(tab.Legs))
	for _, leg := range tab.Legs {
		dto := legDTO{
			RouteID:       leg.RouteID,
			IsWalk:        leg.IsWalk,
			FromStopID:    leg.FromStopID,
			FromStopName:  nameOrFallback(data.Stops[leg.FromStopID].Names, "ja", leg.FromStopID),
			ToStopID:      leg.ToStopID,
			ToStopName:    nameOrFallback(data.Stops[leg.ToStopID].Names, "ja", leg.ToStopID),
			DepartureTime: formatDisplayTime(leg.DepartureSecs),
			ArrivalTime:   formatDisplayTime(leg.ArrivalSecs),
		}
		if !leg.IsWalk {
			if meta, ok := data.RouteMeta[leg.RouteID]; ok {
				dto.RouteName = meta.ShortName
				dto.RouteColor = meta.Color
			}
			if d, ok := delays[delayKey{leg.TripID, leg.ToStopID}]; ok {
				dto.DelayMinutes = d.Delay / 60
				dto.Status = d.Status
			}
		}
		legs = append(legs, dto)
	}

	return &tabDTO{
		Label:         tab.Label,
		ArrivalTime:   formatDisplayTime(tab.ArrivalSecs),
		TransferCount: tab.Transfers,
		FareKnown:     tab.Fare.Known,
		FareCurrency:  tab.Fare.Currency,
		FareTotal:     tab.Fare.Total,
		Legs:          legs,
	}
}

// parseHHMM は "09:00" のような文字列を「00:00からの経過秒数」に変換する。
func parseHHMM(s string) (int, error) {
	parts := strings.Split(s, ":")
	if len(parts) != 2 {
		return 0, fmt.Errorf("invalid time format")
	}
	h, err := strconv.Atoi(parts[0])
	if err != nil {
		return 0, err
	}
	m, err := strconv.Atoi(parts[1])
	if err != nil {
		return 0, err
	}
	return h*3600 + m*60, nil
}

// formatDisplayTime は秒数を表示用の時刻文字列に変換する。
// 24時(86400秒)を超える深夜便は「翌1:15」のような表記にする。
func formatDisplayTime(secs int) string {
	daysOver := secs / 86400
	rem := secs % 86400
	h := rem / 3600
	m := (rem % 3600) / 60
	if daysOver > 0 {
		return fmt.Sprintf("翌%d:%02d", h, m)
	}
	return fmt.Sprintf("%02d:%02d", h, m)
}
