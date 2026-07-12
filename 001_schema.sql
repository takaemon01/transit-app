// Package model は、DBのテーブル構造に対応するデータ構造をまとめたもの。
// (db/001_schema.sql と1対1になるように意図的に作っている)
package model

// StopName は駅名の多言語表現(stop_names テーブルに対応)。
type StopName struct {
	Name    string
	Reading string
}

// Stop は1つの駅・停留所(stops テーブルに対応)。
type Stop struct {
	ID              string
	GroupID         string
	Lat             float64
	Lng             float64
	ICCardSupported bool
	IsBorderHub     bool
	LinkedGroupID   *string
	// 言語コード("ja","en"など) -> 駅名
	Names map[string]StopName
}

// Route は1つの路線(routes テーブルに対応)。
type Route struct {
	ID        string
	AgencyID  string
	ShortName string
	LongName  string
	RouteType int
	Color     string
}

// StopTime は1つの便が1つの駅を通過する時刻(stop_times テーブルに対応)。
// ArrivalSecs / DepartureSecs は「00:00からの経過秒数」で、深夜便は86400を超える。
type StopTime struct {
	StopID        string
	StopSequence  int
	ArrivalSecs   int
	DepartureSecs int
}

// Trip は1つの便(trips テーブルに対応)。StopTimes は StopSequence 昇順で並んでいる前提。
type Trip struct {
	ID        string
	RouteID   string
	ServiceID string
	Headsign  string
	StopTimes []StopTime
}

// Transfer は駅間の徒歩乗換(transfers テーブルに対応)。
type Transfer struct {
	FromStopID string
	ToStopID   string
	MinSecs    int
	Manual     bool
}

// Fare は隣接区間の運賃(fares テーブルに対応)。現地通貨のまま保持する。
type Fare struct {
	RouteID    string
	FromStopID string
	ToStopID   string
	Currency   string
	Price      float64
}

// RealtimeStatus は遅延・運休情報(realtime_status テーブルに対応)。
type RealtimeStatus struct {
	TripID    string
	StopID    string
	DelaySecs int
	Status    string // on_time / delayed / cancelled
}
