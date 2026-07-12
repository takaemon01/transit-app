<!DOCTYPE html>
<html lang="ja">
<head>
<meta charset="UTF-8" />
<meta name="viewport" content="width=device-width, initial-scale=1.0" />
<title>世界路線図+乗換検索(動作確認用)</title>
<link rel="stylesheet" href="https://cdnjs.cloudflare.com/ajax/libs/maplibre-gl/3.6.2/maplibre-gl.min.css" />
<link rel="stylesheet" href="style.css" />
</head>
<body>

<header class="app-header">
  <h1>世界路線図 + 乗換検索</h1>
  <span class="badge">動作確認用(サンプルデータ)</span>
</header>

<main class="layout">
  <section id="panel">
    <div class="field">
      <label for="fromSelect">出発駅</label>
      <select id="fromSelect"></select>
    </div>
    <div class="field">
      <label for="toSelect">到着駅</label>
      <select id="toSelect"></select>
    </div>
    <div class="field">
      <label for="timeInput">出発時刻</label>
      <input type="time" id="timeInput" value="09:00" />
    </div>
    <button class="primary" id="searchBtn">この条件で検索</button>

    <div class="field" style="margin-top:14px;">
      <label for="currencySelect">運賃の表示通貨(設定)</label>
      <select id="currencySelect">
        <option value="JPY">JPY(現地通貨のまま)</option>
        <option value="USD">USD に変換</option>
        <option value="EUR">EUR に変換</option>
        <option value="KRW">KRW に変換</option>
        <option value="TWD">TWD に変換</option>
      </select>
    </div>

    <div class="tabs" id="tabs" style="display:none;">
      <button class="tab-btn active" data-tab="recommended">おすすめ</button>
      <button class="tab-btn" data-tab="fastest">最速</button>
      <button class="tab-btn" data-tab="fewest_transfers">乗換最少</button>
      <button class="tab-btn" data-tab="cheapest">安さ</button>
    </div>

    <div id="results">
      <div class="empty-state">出発駅・到着駅・時刻を選んで検索してください。</div>
    </div>

    <div class="hint">
      ※ このサンプルの時刻表・運賃はテスト用のダミーデータです。実際の公式時刻表・運賃ではありません。<br />
      ※ 地図はMapLibreの無料デモ地図を暫定使用中です(本番はMapTilerに切替予定)。
    </div>
  </section>

  <section id="map"></section>
</main>

<script src="https://cdnjs.cloudflare.com/ajax/libs/maplibre-gl/3.6.2/maplibre-gl.min.js"></script>
<script src="config.js"></script>
<script src="app.js"></script>
</body>
</html>
