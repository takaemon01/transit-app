// Package raptor は、時刻表ベースの乗換検索アルゴリズム(RAPTOR)の実装。
//
// 注意: これは「まず動く最小構成」としての実装で、論文どおりの全ての最適化
// (二分探索によるtrip探索など)までは行っていない。データ量が増えて遅く
// なってきたら、そこを最適化する想定(最初から作り込みすぎない、という
// これまでの開発方針と同じ考え方)。
package raptor

import "math"

const Inf = 1 << 30

// --- データ構造(store.Load() がDBから組み立てる) -------------------------

type NameInfo struct {
	Name    string
	Reading string
}

type StopInfo struct {
	ID              string
	Lat, Lng        float64
	ICCardSupported bool
	Names           map[string]NameInfo
}

type RouteMeta struct {
	ShortName string
	Color     string
}

type Transfer struct {
	ToStopID string
	MinSecs  int
	Manual   bool
}

type Fare struct {
	Currency string
	Price    float64
}

// Trip は「パターン内の1本の便」。Arrivals/Departures は Pattern.StopSeq と
// 同じ長さ・同じ並び順で対応する。
type Trip struct {
	ID         string
	Headsign   string
	Arrivals   []int
	Departures []int
}

// Pattern は「同じ路線・同じ停車順」でまとめた便のグループ。
// GTFSのroute_idは方向違いの便を1つにまとめてしまうため、RAPTORの計算上は
// このPattern単位で扱う(路線名や色の表示にはRouteIDから RouteMeta を引く)。
type Pattern struct {
	ID      string
	RouteID string
	StopSeq []string
	Trips   []*Trip // Departures[0] の昇順でソート済みである前提
}

type Data struct {
	Stops             map[string]StopInfo
	Patterns          map[string]*Pattern
	StopPatterns      map[string][]string       // stopID -> このstopを通るpatternID一覧
	StopPositionInPat map[string]map[string]int // patternID -> stopID -> StopSeq内の位置
	Transfers         map[string][]Transfer     // stopID -> そこから出発できる徒歩乗換
	Fares             map[string]Fare           // "routeID|fromStopID|toStopID" -> 運賃
	RouteMeta         map[string]RouteMeta
}

// --- 検索結果 ---------------------------------------------------------

type Leg struct {
	PatternID     string
	RouteID       string
	TripID        string
	FromStopID    string
	ToStopID      string
	DepartureSecs int
	ArrivalSecs   int
	IsWalk        bool
}

type RoundResult struct {
	Transfers   int
	ArrivalSecs int
	Legs        []Leg
}

type parentInfo struct {
	fromStop string
	leg      Leg
}

// Search は sourceStopID から targetStopID への経路を、乗換回数ごとに
// パレート最適(到着時刻が改善するラウンドだけ)で返す。
// maxTransfers は探索する最大の乗換回数(ラウンド数-1)。
func Search(data *Data, sourceStopID, targetStopID string, departureSecs, maxTransfers int) []RoundResult {
	arrival := map[string]int{}
	for stopID := range data.Stops {
		arrival[stopID] = Inf
	}
	arrival[sourceStopID] = departureSecs

	prevRoundArrival := map[string]int{}
	for k, v := range arrival {
		prevRoundArrival[k] = v
	}

	parent := map[string]parentInfo{}
	marked := map[string]bool{sourceStopID: true}

	var results []RoundResult
	bestSoFar := Inf

	for round := 1; round <= maxTransfers+1; round++ {
		if len(marked) == 0 {
			break
		}
		improved := map[string]bool{}

		// 1. 印がついた駅を通る各パターンについて、乗車できる最初の位置を求める
		patternStart := map[string]int{}
		for stopID := range marked {
			for _, patID := range data.StopPatterns[stopID] {
				pos := data.StopPositionInPat[patID][stopID]
				if cur, ok := patternStart[patID]; !ok || pos < cur {
					patternStart[patID] = pos
				}
			}
		}

		// 2. 各パターンを1回だけなぞる
		for patID, startPos := range patternStart {
			pat := data.Patterns[patID]
			var boarded *Trip
			boardedAt := ""
			boardedDep := 0

			for pos := startPos; pos < len(pat.StopSeq); pos++ {
				stopID := pat.StopSeq[pos]

				if boarded != nil {
					arr := boarded.Arrivals[pos]
					if arr < arrival[stopID] && arr < bestSoFar {
						arrival[stopID] = arr
						improved[stopID] = true
						parent[stopID] = parentInfo{
							fromStop: boardedAt,
							leg: Leg{
								PatternID: patID, RouteID: pat.RouteID, TripID: boarded.ID,
								FromStopID: boardedAt, ToStopID: stopID,
								DepartureSecs: boardedDep, ArrivalSecs: arr,
							},
						}
						if stopID == targetStopID {
							bestSoFar = arr
						}
					}
				}

				// この駅で(前ラウンドまでの到着時刻をもとに)より早い便に乗れないか確認
				avail, ok := prevRoundArrival[stopID]
				if !ok {
					avail = Inf
				}
				if avail < Inf {
					if t := earliestBoardableTrip(pat, pos, avail, boarded); t != nil {
						boarded = t
						boardedAt = stopID
						boardedDep = t.Departures[pos]
					}
				}
			}
		}

		// 3. 徒歩乗換(footpath)を適用
		for stopID := range improved {
			for _, tr := range data.Transfers[stopID] {
				newArr := arrival[stopID] + tr.MinSecs
				if newArr < arrival[tr.ToStopID] {
					arrival[tr.ToStopID] = newArr
					improved[tr.ToStopID] = true
					parent[tr.ToStopID] = parentInfo{
						fromStop: stopID,
						leg: Leg{
							IsWalk:        true,
							FromStopID:    stopID,
							ToStopID:      tr.ToStopID,
							DepartureSecs: arrival[stopID],
							ArrivalSecs:   newArr,
						},
					}
				}
			}
		}

		marked = improved
		prevRoundArrival = map[string]int{}
		for k, v := range arrival {
			prevRoundArrival[k] = v
		}

		if arrival[targetStopID] < Inf {
			results = append(results, RoundResult{
				Transfers:   round - 1,
				ArrivalSecs: arrival[targetStopID],
				Legs:        reconstructPath(parent, sourceStopID, targetStopID),
			})
		}
	}

	return results
}

func earliestBoardableTrip(pat *Pattern, pos int, availableFrom int, currentlyBoarded *Trip) *Trip {
	var best *Trip
	for _, t := range pat.Trips {
		dep := t.Departures[pos]
		if dep < availableFrom {
			continue
		}
		if currentlyBoarded != nil && dep >= currentlyBoarded.Departures[pos] {
			continue
		}
		if best == nil || dep < best.Departures[pos] {
			best = t
		}
	}
	return best
}

func reconstructPath(parent map[string]parentInfo, source, target string) []Leg {
	var legs []Leg
	cur := target
	for cur != source {
		p, ok := parent[cur]
		if !ok {
			break
		}
		legs = append([]Leg{p.leg}, legs...)
		cur = p.fromStop
	}
	return legs
}

// --- 4タブ(おすすめ/最速/乗換最少/安さ) ------------------------------

type FareResult struct {
	Currency string
	Total    float64
	Known    bool
}

type TabResult struct {
	Label       string
	ArrivalSecs int
	Transfers   int
	Legs        []Leg
	Fare        FareResult
}

func computeFare(data *Data, legs []Leg) FareResult {
	total := 0.0
	currency := ""
	known := len(legs) > 0
	for _, leg := range legs {
		if leg.IsWalk {
			continue
		}
		fare, ok := data.Fares[leg.RouteID+"|"+leg.FromStopID+"|"+leg.ToStopID]
		if !ok {
			known = false
			continue
		}
		if currency == "" {
			currency = fare.Currency
		}
		total += fare.Price
	}
	return FareResult{Currency: currency, Total: total, Known: known}
}

func toTab(label string, data *Data, r RoundResult) *TabResult {
	return &TabResult{
		Label: label, ArrivalSecs: r.ArrivalSecs, Transfers: r.Transfers,
		Legs: r.Legs, Fare: computeFare(data, r.Legs),
	}
}

// BuildFourTabs は Search() の結果から「おすすめ/最速/乗換最少/安さ」を作る。
// 運賃データが無い経路しか無い場合、"cheapest" タブは省略される
// (フロント側で「運賃データがありません」と表示する想定)。
func BuildFourTabs(data *Data, results []RoundResult) map[string]*TabResult {
	tabs := map[string]*TabResult{}
	if len(results) == 0 {
		return tabs
	}

	// 乗換最少 = ラウンドを重ねて最初に到達できた結果
	tabs["fewest_transfers"] = toTab("fewest_transfers", data, results[0])

	// 最速 = 到着時刻が最も早い結果
	fastestIdx := 0
	for i, r := range results {
		if r.ArrivalSecs < results[fastestIdx].ArrivalSecs {
			fastestIdx = i
		}
	}
	tabs["fastest"] = toTab("fastest", data, results[fastestIdx])

	// 安さ = 運賃が判明している結果の中で最安のもの
	cheapestIdx := -1
	for i, r := range results {
		fare := computeFare(data, r.Legs)
		if !fare.Known {
			continue
		}
		if cheapestIdx == -1 || fare.Total < computeFare(data, results[cheapestIdx].Legs).Total {
			cheapestIdx = i
		}
	}
	if cheapestIdx >= 0 {
		tabs["cheapest"] = toTab("cheapest", data, results[cheapestIdx])
	}

	// おすすめ = 到着時刻・乗換回数を正規化して合算したスコアが最小のもの(簡易ヒューリスティック)
	minArrival, maxArrival := results[0].ArrivalSecs, results[0].ArrivalSecs
	minTransfers, maxTransfers := results[0].Transfers, results[0].Transfers
	for _, r := range results {
		minArrival = minInt(minArrival, r.ArrivalSecs)
		maxArrival = maxInt(maxArrival, r.ArrivalSecs)
		minTransfers = minInt(minTransfers, r.Transfers)
		maxTransfers = maxInt(maxTransfers, r.Transfers)
	}
	bestScore := math.Inf(1)
	bestIdx := 0
	for i, r := range results {
		arrivalScore := 0.0
		if maxArrival > minArrival {
			arrivalScore = float64(r.ArrivalSecs-minArrival) / float64(maxArrival-minArrival)
		}
		transferScore := 0.0
		if maxTransfers > minTransfers {
			transferScore = float64(r.Transfers-minTransfers) / float64(maxTransfers-minTransfers)
		}
		score := arrivalScore + transferScore
		if score < bestScore {
			bestScore = score
			bestIdx = i
		}
	}
	tabs["recommended"] = toTab("recommended", data, results[bestIdx])

	return tabs
}

func minInt(a, b int) int {
	if a < b {
		return a
	}
	return b
}

func maxInt(a, b int) int {
	if a > b {
		return a
	}
	return b
}
