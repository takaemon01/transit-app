# --- ビルド用ステージ -------------------------------------------------
FROM golang:1.22-alpine AS build
WORKDIR /app

COPY go.mod ./
COPY go.sum* ./
# go.sum が無い状態でもビルドできるよう、依存関係を解決してから go build する
RUN go mod download 2>/dev/null || true

COPY . .
RUN go mod tidy && CGO_ENABLED=0 go build -o /transit-backend .

# --- 実行用ステージ(軽量) ---------------------------------------------
FROM alpine:3.19
RUN apk add --no-cache ca-certificates
COPY --from=build /transit-backend /transit-backend

EXPOSE 8080
CMD ["/transit-backend"]
