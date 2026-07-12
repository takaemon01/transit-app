// Package store は、PostgreSQLからデータを読み込み、RAPTORエンジンが使う
// メモリ上のグラフ構造(raptor.Data)を組み立てる。
//
// 検索のたびにDBへ問い合わせると遅くなるため、起動時(と定期的な再読み込み時)に
// 一度だけ全データをメモリに展開する設計にしている
// (「検索エンジンはメモリ上のグラフで動かす」というこれまでの方針どおり)。
package store

import (
	"database/sql"
	"fmt"
	"sort"

	_ "github.com/lib/pq"

	"transit-backend/internal/raptor"
)

type Store struct {
	db   *sql.DB
	Data *raptor.Data
}

func Open(databaseURL string) (*Store, error) {
	db, err := sql.Open("postgres", databaseURL)
	if err != nil {
		return nil, err
	}
	if err := db.Ping(); err != nil {
		return nil, err
	}
	return &Store{db: db}, nil
}

func (s *Store) Close() error {
	return s.db.Close()
}

// DB は、RAPTOR用のキャッシュに含めていない情報(遅延情報など、頻繁に
// 更新される想定のデータ)を直接問い合わせるためにハンドラ層へ公開する。
func (s *Store) DB() *sql.DB {
	return s.db
}

// Load はDBから全データを読み込み、s.Data を組み立て直す。
func (s *Store) Load() error {
	data := &raptor.Data{
		Stops:             map[string]raptor.StopInfo{},
		Patterns:          map[string]*raptor.Pattern{},
		StopPatterns:      map[string][]string{},
		StopPositionInPat: map[string]map[string]int{},
		Transfers:         map[string][]raptor.Transfer{},
		Fares:             map[string]raptor.Fare{},
		RouteMeta:         map[string]raptor.RouteMeta{},
	}

	if err := s.loadStops(data); err != nil {
		return fmt.Errorf("loadStops: %w", err)
	}
	if err := s.loadRoutes(data); err != nil {
		return fmt.Errorf("loadRoutes: %w", err)
	}
	if err := s.loadTransfers(data); err != nil {
		return fmt.Errorf("loadTransfers: %w", err)
	}
	if err := s.loadFares(data); err != nil {
		return fmt.Errorf("loadFares: %w", err)
	}
	if err := s.loadTripsAndBuildPatterns(data); err != nil {
		return fmt.Errorf("loadTripsAndBuildPatterns: %w", err)
	}

	s.Data = data
	return nil
}

func (s *Store) loadStops(data *raptor.Data) error {
	rows, err := s.db.Query(`SELECT stop_id, latitude, longitude, ic_card_supported FROM stops`)
	if err != nil {
		return err
	}
	defer rows.Close()

	for rows.Next() {
		var id string
		var lat, lng float64
		var ic bool
		if err := rows.Scan(&id, &lat, &lng, &ic); err != nil {
			return err
		}
		data.Stops[id] = raptor.StopInfo{
			ID: id, Lat: lat, Lng: lng, ICCardSupported: ic,
			Names: map[string]raptor.NameInfo{},
		}
	}
	if err := rows.Err(); err != nil {
		return err
	}

	nameRows, err := s.db.Query(`SELECT stop_id, language_code, name, COALESCE(reading, '') FROM stop_names`)
	if err != nil {
		return err
	}
	defer nameRows.Close()
	for nameRows.Next() {
		var stopID, lang, name, reading string
		if err := nameRows.Scan(&stopID, &lang, &name, &reading); err != nil {
			return err
		}
		if info, ok := data.Stops[stopID]; ok {
			info.Names[lang] = raptor.NameInfo{Name: name, Reading: reading}
			data.Stops[stopID] = info
		}
	}
	return nameRows.Err()
}

func (s *Store) loadRoutes(data *raptor.Data) error {
	rows, err := s.db.Query(`SELECT route_id, route_short_name, route_color FROM routes`)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var id, name, color string
		if err := rows.Scan(&id, &name, &color); err != nil {
			return err
		}
		data.RouteMeta[id] = raptor.RouteMeta{ShortName: name, Color: color}
	}
	return rows.Err()
}

func (s *Store) loadTransfers(data *raptor.Data) error {
	rows, err := s.db.Query(`SELECT from_stop_id, to_stop_id, min_transfer_secs, is_manual_override FROM transfers`)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var from, to string
		var secs int
		var manual bool
		if err := rows.Scan(&from, &to, &secs, &manual); err != nil {
			return err
		}
		data.Transfers[from] = append(data.Transfers[from], raptor.Transfer{
			ToStopID: to, MinSecs: secs, Manual: manual,
		})
	}
	return rows.Err()
}

func (s *Store) loadFares(data *raptor.Data) error {
	rows, err := s.db.Query(`SELECT route_id, from_stop_id, to_stop_id, currency_code, price FROM fares`)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var routeID, from, to, currency string
		var price float64
		if err := rows.Scan(&routeID, &from, &to, &currency, &price); err != nil {
			return err
		}
		key := routeID + "|" + from + "|" + to
		data.Fares[key] = raptor.Fare{Currency: currency, Price: price}
	}
	return rows.Err()
}

type tripRow struct {
	tripID   string
	routeID  string
	headsign string
}

type stEntry struct {
	stopID                  string
	arrivalSecs, departSecs int
}

// loadTripsAndBuildPatterns は trips/stop_times を読み込み、
// 「同じ路線・同じ停車順」の便ごとにグループ化して RAPTOR 用の Pattern を作る。
// GTFSの route_id は方向違いの便を1つにまとめてしまうため、このグループ化が必要になる。
func (s *Store) loadTripsAndBuildPatterns(data *raptor.Data) error {
	tripRows, err := s.db.Query(`SELECT trip_id, route_id, COALESCE(trip_headsign, '') FROM trips`)
	if err != nil {
		return err
	}
	trips := map[string]tripRow{}
	for tripRows.Next() {
		var t tripRow
		if err := tripRows.Scan(&t.tripID, &t.routeID, &t.headsign); err != nil {
			tripRows.Close()
			return err
		}
		trips[t.tripID] = t
	}
	if err := tripRows.Err(); err != nil {
		tripRows.Close()
		return err
	}
	tripRows.Close()

	stRows, err := s.db.Query(`SELECT trip_id, stop_id, stop_sequence, arrival_secs, departure_secs
                                FROM stop_times ORDER BY trip_id, stop_sequence`)
	if err != nil {
		return err
	}
	defer stRows.Close()

	stopTimesByTrip := map[string][]stEntry{}
	for stRows.Next() {
		var tripID, stopID string
		var seq, arr, dep int
		if err := stRows.Scan(&tripID, &stopID, &seq, &arr, &dep); err != nil {
			return err
		}
		stopTimesByTrip[tripID] = append(stopTimesByTrip[tripID], stEntry{stopID, arr, dep})
	}
	if err := stRows.Err(); err != nil {
		return err
	}

	patternByKey := map[string]*raptor.Pattern{}

	for tripID, sts := range stopTimesByTrip {
		t, ok := trips[tripID]
		if !ok {
			continue
		}
		seq := make([]string, len(sts))
		for i, e := range sts {
			seq[i] = e.stopID
		}
		key := fmt.Sprintf("%s::%v", t.routeID, seq)

		pat, ok := patternByKey[key]
		if !ok {
			pat = &raptor.Pattern{ID: key, RouteID: t.routeID, StopSeq: seq}
			patternByKey[key] = pat
		}

		arrivals := make([]int, len(sts))
		departs := make([]int, len(sts))
		for i, e := range sts {
			arrivals[i] = e.arrivalSecs
			departs[i] = e.departSecs
		}
		pat.Trips = append(pat.Trips, &raptor.Trip{
			ID: tripID, Headsign: t.headsign,
			Arrivals: arrivals, Departures: departs,
		})
	}

	for _, pat := range patternByKey {
		sort.Slice(pat.Trips, func(i, j int) bool {
			return pat.Trips[i].Departures[0] < pat.Trips[j].Departures[0]
		})
		data.Patterns[pat.ID] = pat

		data.StopPositionInPat[pat.ID] = map[string]int{}
		for pos, stopID := range pat.StopSeq {
			data.StopPatterns[stopID] = append(data.StopPatterns[stopID], pat.ID)
			data.StopPositionInPat[pat.ID][stopID] = pos
		}
	}

	return nil
}
