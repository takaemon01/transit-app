// transit-backend は、乗換検索APIサーバーの起動処理。
package main

import (
	"log"
	"net/http"
	"os"

	"transit-backend/internal/api"
	"transit-backend/internal/store"
)

func main() {
	dbURL := getEnv("DATABASE_URL", "postgres://transit:transit_dev_password@localhost:5432/transit?sslmode=disable")
	port := getEnv("PORT", "8080")

	st, err := store.Open(dbURL)
	if err != nil {
		log.Fatalf("DB接続に失敗しました: %v", err)
	}
	defer st.Close()

	log.Println("DBからデータを読み込んでいます...")
	if err := st.Load(); err != nil {
		log.Fatalf("データの読み込みに失敗しました: %v", err)
	}
	log.Printf("読み込み完了: 駅 %d件 / パターン %d件", len(st.Data.Stops), len(st.Data.Patterns))

	server := api.NewServer(st, st.DB())
	log.Printf("APIサーバーを起動します: http://localhost:%s", port)
	if err := http.ListenAndServe(":"+port, server.Routes()); err != nil {
		log.Fatalf("サーバーの起動に失敗しました: %v", err)
	}
}

func getEnv(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}
