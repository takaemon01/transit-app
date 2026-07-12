services:
  db:
    image: postgis/postgis:16-3.4
    environment:
      POSTGRES_DB: transit
      POSTGRES_USER: transit
      POSTGRES_PASSWORD: transit_dev_password
    ports:
      - "5432:5432"
    volumes:
      # ここに置いたSQLファイルは、初回起動時にファイル名の順番(001, 002, 003...)で
      # 自動的に実行される(公式postgresイメージの標準機能)。
      - ./db:/docker-entrypoint-initdb.d
      - pgdata:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U transit"]
      interval: 5s
      timeout: 5s
      retries: 10

  backend:
    build: ./backend
    environment:
      DATABASE_URL: postgres://transit:transit_dev_password@db:5432/transit?sslmode=disable
      PORT: "8080"
    ports:
      - "8080:8080"
    depends_on:
      db:
        condition: service_healthy

volumes:
  pgdata:
