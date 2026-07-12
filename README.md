# QUICKSTART

## 事前に必要なもの

1. **Docker Desktop**(未インストールなら): https://www.docker.com/products/docker-desktop/
   インストール後、一度起動しておいてください。
2. ブラウザ(Chrome/Edge/Safariなど、普段お使いのもので構いません)

## 手順

### 1. ターミナルでこのフォルダに移動する

```bash
cd transit-app
```

### 2. DB + バックエンドAPIを起動する

```bash
docker compose up --build
```

初回はGoのビルドとPostgreSQLの初期化が走るため、数分かかります。
以下のようなログが出れば起動成功です。

```
backend-1  | APIサーバーを起動します: http://localhost:8080
```

### 3. 動作確認する(APIが立ち上がっているか)

別のターミナルを開いて:

```bash
curl http://localhost:8080/api/health
```

`{"status":"ok"}` が返ってくればOKです。

### 4. フロントエンドを開く

`web/index.html` をブラウザでダブルクリックして開いてください。

- 出発駅・到着駅・時刻を選んで「この条件で検索」を押すと、4タブ(おすすめ/最速/乗換最少/安さ)で結果が出ます
- 例: 出発駅「品川」→到着駅「上野」、09:00 で検索すると、秋葉原での3分遅延サンプルが結果に出ます
- 地図上の駅(緑の丸)をクリックすると、出発駅→到着駅の順で自動入力されます

### 5. (任意)DB容量を確認する

Supabase無料枠(500MB)に対してどれくらい使っているかの目安を見る場合:

```bash
docker compose exec db psql -U transit -d transit -f /docker-entrypoint-initdb.d/../../scripts/check_capacity.sql
```

※ パスがうまく通らない場合は、`scripts/check_capacity.sql` の中身をコピーして
`docker compose exec db psql -U transit -d transit` で開いたpsqlに直接貼り付けても実行できます。

### 6. 停止する

```bash
docker compose down
```

(データも消してやり直したい場合は `docker compose down -v`)

## 実データを取り込みたくなったら

```bash
cd ingest
pip install -r requirements.txt --break-system-packages
python3 gtfs_ingest.py --gtfs-zip <ダウンロードしたGTFSのzip> --group-id japan --agency-id <事業者ID> \
    --db-url postgres://transit:transit_dev_password@localhost:5432/transit
```

取り込み後、バックエンドにデータを再読み込みさせる:

```bash
curl -X POST http://localhost:8080/api/reload
```

（`curl`はGET/POSTのメソッドを指定できるコマンドで、`-X POST`はPOSTメソッドで
リクエストするという意味です。特別なインストールは不要で、Mac/Linuxには標準搭載、
Windowsも最近のバージョンなら標準で使えます。）

## うまくいかないとき

`docker compose up --build` でエラーが出た場合、そのエラーメッセージをそのまま
貼り付けて教えてください。Go/Docker環境がこちらに無いため実行確認ができておらず、
最初の1回で何かエラーが出る可能性があります。すぐに修正します。
