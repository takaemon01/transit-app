# 世界路線図 + 乗換検索アプリ(開発中・ローカル動作確認版)

これまでの設計方針に沿った、動く最小構成です。

- DB: PostgreSQL + PostGIS(共通スキーマ、表示グループはyamlではなくDBの`display_groups`テーブルで管理)
- 検索エンジン: Go(RAPTORアルゴリズム)
- データ取り込み: Python(GTFS zip → DB)
- フロントエンド: 素のHTML/JS + MapLibre GL(動作確認用。将来Flutterへ置き換える想定)

## ディレクトリ構成

```
transit-app/
├── docker-compose.yml     DB+バックエンドをまとめて起動
├── db/                    スキーマ・インデックス・サンプルデータ(SQL)
├── ingest/                GTFS取り込みバッチ(Python)
├── backend/               検索API(Go, RAPTOR実装)
├── web/                   動作確認用フロントエンド
└── scripts/               容量確認など運用系スクリプト
```

## 動かし方

`QUICKSTART.md` を参照してください。

## 重要な注意点

- `db/003_seed_sample.sql` の時刻表・運賃は**テスト用のダミーデータ**です。実際の公式時刻表・運賃ではありません。
- 実データを取り込むには `ingest/sources.md` を参照し、ODPT等から取得したGTFSを `ingest/gtfs_ingest.py` で取り込んでください。
- 地図は動作確認用にMapLibreの無料デモスタイルを使っています。本番公開時は`web/config.js`の`MAP_STYLE_URL`をMapTilerの契約後URLに差し替えてください。
- このGoコード・SQLコードは、開発環境にGo/Docker/PostgreSQLが無かったため、**この場ではコンパイル・実行確認ができていません**。Python側のGTFS取り込み・検証ロジックのみ、実際に動かして確認済みです。`docker compose up --build` を実行した際にエラーが出たら、そのエラーメッセージをそのまま教えてください、すぐに修正します。
