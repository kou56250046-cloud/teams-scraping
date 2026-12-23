# Teams のチャットを Microsoft Graph から読み取りだけで取得するローカルサーバー（Windows PowerShell 5.1）。
# 127.0.0.1 だけで待ち受け、ツール本体（index.html）を配り、画面のボタンから頼まれたチャットを data/raw/ に保存する。
#
# 使い方: Teamsナレッジを開く.bat をダブルクリック（powershell -ExecutionPolicy Bypass -File server.ps1）
#   -Mock       Graph を呼ばず fetcher/mock/ のダミーを返す（テスト・デモ用。サインインしない）
#   -NoBrowser  ブラウザを開かない（テスト用）   -Port 待ち受けるポート（既定 8770）
#   -DataDir    保存先（既定はツール本体と同じフォルダの data）   -KeyFile 合言葉を書き出すファイル（テスト用）
#
# 外へ出るのは Microsoft のサインインと graph.microsoft.com への GET だけ（権限は Chat.Read・User.Read）。
# 画面からの要求は、Host・合言葉（起動ごとの乱数）・POST の Origin を確かめ、通らなければ 403。
param(
    [switch]$Mock,
    [switch]$NoBrowser,
    [int]$Port = 8770,
    [string]$DataDir = '',
    [string]$KeyFile = ''
)
$ErrorActionPreference = 'Stop'
# ツール本体の場所。① 同じフォルダの teams-knowledge-tool.html（画面からダウンロードして 1 つのフォルダに並べた形）
# ② リポジトリの配置（fetcher\ の 1 つ上の index.html）。同じフォルダの index.html は見ない（無関係なものを配らないため）。
# ② は自分のフォルダ名が fetcher のときだけ見る（ダウンロードフォルダなどに置いたとき、その親の index.html を拾わない）
$Root = $null
$Html = Join-Path $PSScriptRoot 'teams-knowledge-tool.html'
if (Test-Path -LiteralPath $Html -PathType Leaf) { $Root = $PSScriptRoot }
elseif ((Split-Path -Leaf $PSScriptRoot) -eq 'fetcher' -and (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'index.html') -PathType Leaf)) {
    $Root = Split-Path -Parent $PSScriptRoot
    $Html = Join-Path $Root 'index.html'
}
if (-not $Root) {
    Write-Host 'ツール本体が見つかりません。' -ForegroundColor Red
    Write-Host ('server.ps1 と同じフォルダ（{0}）に teams-knowledge-tool.html を置いてください。' -f $PSScriptRoot) -ForegroundColor Yellow
    Write-Host '名前に (1) などが付いていたら、teams-knowledge-tool.html に直してください。' -ForegroundColor Yellow
    exit 1
}
$MockDir = Join-Path $PSScriptRoot 'mock'
if (-not $DataDir) { $DataDir = Join-Path $Root 'data' }
$RawDir = Join-Path $DataDir 'raw'
$StatePath = Join-Path $DataDir 'state.json'
$Utf8 = New-Object System.Text.UTF8Encoding $false
$Origin = 'http://127.0.0.1:' + $Port
$MaxHeaderBytes = 32768    # 127.0.0.1 のほかのツールの Cookie も乗ってくるので余裕を持たせる
$MaxBodyBytes = 4096
$HeaderDeadlineMs = 2000   # ゆっくり送る接続で後ろの要求がふさがれないよう短くする
$MaxRetry = 5
$OverlapMinutes = 2        # 次の差分の基準を、取得を始めた時刻より前に抑える幅（取得中の編集・時計のずれを取りこぼさない）

function Get-Short([string]$s, [int]$n) {
    $s = ([string]$s) -replace '\s+', ' '
    if ($s.Length -gt $n) { return $s.Substring(0, $n) + '…' }
    return $s
}
# 会話名など外から来た文字列も出すので、制御文字（端末の制御シーケンス）は ? にして出す
function Write-Log([string]$msg, [string]$color = 'Gray') { Write-Host ('{0}  {1}' -f (Get-Date).ToString('HH:mm:ss'), ($msg -replace '[\x00-\x1F\x7F-\x9F]', '?')) -ForegroundColor $color }
function Get-UtcNow { return (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ') }
function Get-LocalIso { return (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz') }
function Get-Fnv([string]$s) {
    $h = [uint64]2166136261
    foreach ($b in [Text.Encoding]::UTF8.GetBytes($s)) { $h = (($h -bxor [uint64]$b) * 16777619) % 4294967296 }
    return ([uint32]$h).ToString('x8')
}
function Write-TextAtomic([string]$path, [string]$text) {
    # 一時名で書いてから置き換える（途中で窓を閉じても、書きかけが正式な名前で残らない）
    $tmp = $path + '.tmp'
    [IO.File]::WriteAllText($tmp, $text, $Utf8)
    # Move-Item -Force は「消してから移す」ので、その間で落ちると元のファイルが無くなる。既存があれば Replace で置き換える
    # 控えは作らない。$null を渡すと空文字に変わって例外になるので [NullString]::Value を渡す
    if ([IO.File]::Exists($path)) { [IO.File]::Replace($tmp, $path, [NullString]::Value) } else { [IO.File]::Move($tmp, $path) }
}

# ---------------------------------------------------------------- Graph（文字列のまま受け取る）
# 既定のハッシュテーブルで受けると日時が DateTime になり、5.1 の ConvertTo-Json で /Date(…)/ に化ける。
# -OutputType Json で文字列のまま受け、5.1 の ConvertFrom-Json で読む（5.1 は ISO の文字列を文字列のまま残す）
$MockHits = @{}
function Get-MockJson([string]$uri) {
    if ($uri -match '^v1\.0/me\?') { return [IO.File]::ReadAllText((Join-Path $MockDir 'me.json'), $Utf8) }
    if ($uri -match '^v1\.0/me/chats') { return [IO.File]::ReadAllText((Join-Path $MockDir 'chats.json'), $Utf8) }
    $page = 'p1'
    if ($uri -match '^mock:([a-z0-9]+):(p\d+)$') { $alias = $Matches[1]; $page = $Matches[2] }
    elseif ($uri -match '^v1\.0/chats/19:mock-([a-z0-9]+)@[^/]+/messages') { $alias = $Matches[1]; if ($uri -match '\$filter=') { $page = 'delta' } }
    else { throw ('mock にない URI: ' + $uri) }
    $hit = $alias + ':' + $page
    $MockHits[$hit] = 1 + [int]$MockHits[$hit]
    $e = $null
    if ($alias -eq 'fail') { $e = New-Object Exception 'Response status code does not indicate success: 500 (InternalServerError). {"error":{"code":"InternalServerError"}}'; $e.Data['status'] = 500 }
    elseif ($hit -eq 'group5:p2' -and $MockHits[$hit] -eq 1) { $e = New-Object Exception 'Response status code does not indicate success: 429 (TooManyRequests).'; $e.Data['status'] = 429; $e.Data['retryAfter'] = 1 }
    if ($e) { throw $e }
    $f = Join-Path $MockDir ('messages-' + $alias + '-' + $page + '.json')
    if (-not (Test-Path -LiteralPath $f)) { return '{"value":[]}' }
    return [IO.File]::ReadAllText($f, $Utf8)
}
function Get-ErrStatus($err) {
    $ex = $err.Exception
    if ($ex.Data -and $ex.Data['status']) { return [int]$ex.Data['status'] }
    try { if ($ex.Response -and $ex.Response.StatusCode) { return [int]$ex.Response.StatusCode } } catch { }
    $text = [string]$ex.Message + ' ' + [string]$err.ErrorDetails
    if ($text -match 'TooManyRequests') { return 429 }
    if ($text -match '\b([45]\d\d)\b') { return [int]$Matches[1] }
    return 0
}
function Get-ErrCode($err) {
    $text = [string]$err.Exception.Message + ' ' + [string]$err.ErrorDetails
    if ($text -match '"code"\s*:\s*"([^"]+)"') { return $Matches[1] }
    if ($text -match '\b(Forbidden|Unauthorized|NotFound|BadRequest|TooManyRequests|InternalServerError)\b') { return $Matches[1] }
    return ''
}
function Get-RetryAfter($err) {
    $ex = $err.Exception
    if ($ex.Data -and $ex.Data['retryAfter']) { return [int]$ex.Data['retryAfter'] }
    try { $d = $ex.Response.Headers.RetryAfter.Delta; if ($d) { return [Math]::Max(1, [int]$d.TotalSeconds) } } catch { }
    return 10
}
function Invoke-GraphJson([string]$uri) {
    for ($try = 0; ; $try++) {
        try {
            if ($Mock) { return (Get-MockJson $uri) }
            return [string](Invoke-MgGraphRequest -Method GET -Uri $uri -OutputType Json)
        } catch {
            if ((Get-ErrStatus $_) -eq 429 -and $try -lt $MaxRetry) {
                $wait = Get-RetryAfter $_
                Write-Log ('混み合っているので {0} 秒待って続けます（{1} 回目）' -f $wait, ($try + 1)) 'Yellow'
                Start-Sleep -Seconds $wait
                continue
            }
            throw
        }
    }
}
# nextLink を最後までたどり、value を集める
function Get-AllValues([string]$uri) {
    $items = New-Object System.Collections.ArrayList
    $pages = 0
    $next = $uri
    while ($next) {
        $o = (Invoke-GraphJson $next) | ConvertFrom-Json
        foreach ($v in @($o.value)) { if ($null -ne $v) { [void]$items.Add($v) } }
        $pages++
        $next = [string]$o.'@odata.nextLink'
    }
    return [pscustomobject]@{ Items = $items; Pages = $pages }
}

# ---------------------------------------------------------------- 取得記録（data/state.json）
function Read-State {
    $st = @{}
    if (-not (Test-Path -LiteralPath $StatePath)) { return $st }
    try {
        $o = [IO.File]::ReadAllText($StatePath, $Utf8) | ConvertFrom-Json
        if ($o.schema -ne 'teams-fetch-state/1') { throw 'schema が違います' }
        foreach ($p in $o.chats.PSObject.Properties) { $st[$p.Name] = @{ maxModified = [string]$p.Value.maxModified; lastFetchedAt = [string]$p.Value.lastFetchedAt; lastFile = [string]$p.Value.lastFile } }
    } catch {
        # 壊れていたら空として扱い、元のファイルは残す
        $bk = $StatePath + '.broken-' + (Get-Date).ToString('yyyyMMdd-HHmmss')
        Move-Item -LiteralPath $StatePath -Destination $bk -Force
        Write-Log ('取得記録が読めないので空から始めます（元のファイルは {0}）' -f (Split-Path -Leaf $bk)) 'Yellow'
        $st = @{}
    }
    return $st
}
function Save-State($st) {
    $chats = [ordered]@{}
    foreach ($k in ($st.Keys | Sort-Object)) { $chats[$k] = [ordered]@{ maxModified = $st[$k].maxModified; lastFetchedAt = $st[$k].lastFetchedAt; lastFile = $st[$k].lastFile } }
    Write-TextAtomic $StatePath (ConvertTo-Json -InputObject ([ordered]@{ schema = 'teams-fetch-state/1'; chats = $chats }) -Depth 5)
}

# ---------------------------------------------------------------- チャットの一覧と取得
$Me = @{ id = ''; displayName = '' }
$KnownChats = @{}   # この起動中に /me/chats に出たチャットだけを取得できる
$TypeMap = @{ oneOnOne = '1on1'; group = 'group'; meeting = 'meeting' }

function Get-ChatName($c) {
    if ($c.topic) { return [string]$c.topic }
    $others = @(@($c.members) | Where-Object { $_ -and [string]$_.userId -ne $Me.id } | ForEach-Object { [string]$_.displayName } | Where-Object { $_ })
    if ($others.Count -eq 0) { return '（名前なし）' }
    $name = ($others | Select-Object -First 3) -join '、'
    if ($others.Count -gt 3) { $name += (' ほか {0} 人' -f ($others.Count - 3)) }
    return $name
}
function Get-Chats {
    $st = Read-State
    $r = Get-AllValues 'v1.0/me/chats?$expand=members&$top=50'
    $KnownChats.Clear()
    $list = foreach ($c in $r.Items) {
        $id = [string]$c.id
        $name = Get-ChatName $c
        $type = $TypeMap[[string]$c.chatType]; if (-not $type) { $type = 'unknown' }
        $KnownChats[$id] = @{ name = $name; type = $type; chatType = [string]$c.chatType }
        $s = $st[$id]
        [ordered]@{ id = $id; name = $name; type = $type; updated = [string]$c.lastUpdatedDateTime; lastFetchedAt = $(if ($s) { $s.lastFetchedAt } else { '' }); hasState = [bool]($s -and $s.maxModified) }
    }
    $list = @($list | Sort-Object { $_.updated } -Descending)
    Write-Log ('チャットの一覧 {0} 件' -f $list.Count)
    return [ordered]@{ ok = $true; me = @{ displayName = $Me.displayName }; chats = $list }
}
function Get-SafeName([string]$s) {
    # 使える文字を許可リストで決める（文字・数字・- だけ）。. ・制御文字・記号・絵文字（サロゲート）は _ にするので、
    # 30 文字で切ってもサロゲートペアを割らず、/api/raw/ の検査（..）にも掛からない
    $t = ($s -replace '[^\p{L}\p{N}\-]+', '_').Trim('_')
    if ($t.Length -gt 30) { $t = $t.Substring(0, 30) }
    if (-not $t) { $t = 'chat' }
    return $t
}
function Get-Messages([string]$chatId, [string]$mode) {
    $info = $KnownChats[$chatId]
    $st = Read-State
    $prev = $st[$chatId]
    $since = $null
    if ($mode -eq 'delta' -and $prev -and $prev.maxModified) { $since = $prev.maxModified } else { $mode = 'full' }
    Write-Log ('取得を始めます: {0}（{1}）' -f $info.name, $(if ($mode -eq 'delta') { '新しい分だけ' } else { '全件' })) 'Cyan'
    $uri = 'v1.0/chats/' + $chatId + '/messages?$top=50'
    if ($mode -eq 'delta') { $uri += '&$orderby=lastModifiedDateTime%20desc&$filter=lastModifiedDateTime%20gt%20' + $since }
    $fetchStart = [DateTimeOffset]::UtcNow
    $r = Get-AllValues $uri
    $msgs = $r.Items.ToArray()

    # 最新の lastModifiedDateTime（Graph の文字列のまま持ち、次の差分の $filter にそのまま使う）と期間
    $maxMod = $(if ($prev) { $prev.maxModified } else { '' }); $maxT = [DateTimeOffset]::MinValue
    if ($maxMod) { $maxT = [DateTimeOffset]::Parse($maxMod, [Globalization.CultureInfo]::InvariantCulture) }
    $prevT = $maxT
    $oldest = $null; $newest = $null
    foreach ($m in $msgs) {
        $lm = [string]$m.lastModifiedDateTime
        if ($lm) { $t = [DateTimeOffset]::Parse($lm, [Globalization.CultureInfo]::InvariantCulture); if ($t -gt $maxT) { $maxT = $t; $maxMod = $lm } }
        $cr = [string]$m.createdDateTime
        if ($cr) { if (-not $oldest -or $cr -lt $oldest) { $oldest = $cr }; if (-not $newest -or $cr -gt $newest) { $newest = $cr } }
    }
    # ページをたどる間に編集された発言は、今回の raw に入らないことがある（読み終えたページの発言が編集されたなど）。
    # 基準を「取得を始めた時刻 − 余裕」より後ろに進めず、その分は次の差分で取り直す（重なりは normalize が ID で 1 件にまとめる）
    $cap = $fetchStart.AddMinutes(-$OverlapMinutes)
    if ($maxT -gt $cap) {
        if ($prevT -ge $cap) { $maxMod = $prev.maxModified }
        else { $maxMod = $cap.UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ss.fffZ', [Globalization.CultureInfo]::InvariantCulture) }
    }
    $now = Get-UtcNow
    $s = @{ maxModified = $maxMod; lastFetchedAt = $now; lastFile = $(if ($prev) { $prev.lastFile } else { '' }) }

    if ($msgs.Count -eq 0 -and $mode -eq 'delta') {
        $st[$chatId] = $s; Save-State $st
        Write-Log ('新しい発言なし: {0}' -f $info.name)
        return [ordered]@{ ok = $true; file = $null; mode = $mode; count = 0; pages = $r.Pages; oldest = $null; newest = $null }
    }

    $stamp = Get-Date
    $rand = -join ((1..6) | ForEach-Object { [char](97 + (Get-Random -Maximum 26)) })
    $raw = [ordered]@{
        schema = 'teams-raw/1'
        fileId = 'raw-' + $stamp.ToString('yyyyMMdd-HHmm') + '-' + $rand
        meta = [ordered]@{
            source = 'graph'; conversationKey = $chatId; conversationName = $info.name; conversationType = $info.type; view = 'main'
            url = $null; extractedAt = (Get-LocalIso); extractorVersion = 'graph-fetch/1'
            reachedTop = ($mode -eq 'full'); stopReason = $(if ($mode -eq 'full') { 'top' } else { 'delta' })
            messageCount = $msgs.Count; collapsed = @(); mode = $mode; since = $since; chatType = $info.chatType
        }
        messages = $msgs
    }
    if (-not (Test-Path -LiteralPath $RawDir)) { [void](New-Item -ItemType Directory -Path $RawDir) }
    $base = 'raw_graph_' + (Get-SafeName $info.name) + '_' + (Get-Fnv $chatId) + '_' + $stamp.ToString('yyyyMMdd-HHmmss') + $(if ($mode -eq 'delta') { '_delta' } else { '' })
    $name = $base + '.json'
    for ($i = 2; Test-Path -LiteralPath (Join-Path $RawDir $name); $i++) { $name = $base + '-' + $i + '.json' }   # 上書きしない
    Write-TextAtomic (Join-Path $RawDir $name) (ConvertTo-Json -InputObject $raw -Depth 20 -Compress)
    $s.lastFile = $name
    Write-Log ('保存しました: {0}（{1} 件・{2} ページ）' -f $name, $msgs.Count, $r.Pages) 'Green'
    # raw は保存済み。取得記録だけ書けなかったとき（ほかのソフトが掴んでいるなど）は、失敗ではなく「記録できず」として返す
    $stateError = $null
    try { $st[$chatId] = $s; Save-State $st }
    catch { $stateError = Get-Short $_.Exception.Message 200; Write-Log ('取得記録を更新できませんでした: ' + $stateError) 'Yellow' }
    return [ordered]@{ ok = $true; file = $name; mode = $mode; count = $msgs.Count; pages = $r.Pages; oldest = $oldest; newest = $newest; stateError = $stateError }
}
function Get-RawList {
    $files = @()
    if (Test-Path -LiteralPath $RawDir) {
        $files = @(Get-ChildItem -LiteralPath $RawDir -Filter 'raw_*.json' -File | Sort-Object Name | ForEach-Object {
            [ordered]@{ name = $_.Name; size = $_.Length; modified = $_.LastWriteTimeUtc.ToString('yyyy-MM-ddTHH:mm:ssZ') }
        })
    }
    return [ordered]@{ ok = $true; files = $files }
}

# ---------------------------------------------------------------- HTTP（127.0.0.1 だけ・合言葉つき）
# 起動のたびに合言葉を作り、ブラウザで開く URL（/?k=…）で渡す。画面はそれを sessionStorage に移して URL から消し、
# /api/ には X-Key ヘッダで付けて送る。ほかのサイト・同じ PC のほかのプロセスは合言葉を知らないので使えない
$kb = New-Object byte[] 32
$rng = [Security.Cryptography.RandomNumberGenerator]::Create(); $rng.GetBytes($kb); $rng.Dispose()
$Key = -join ($kb | ForEach-Object { $_.ToString('x2') })

function Send-Response($stream, [int]$code, [string]$type, [byte[]]$body) {
    $reason = @{ 200 = 'OK'; 400 = 'Bad Request'; 403 = 'Forbidden'; 404 = 'Not Found'; 405 = 'Method Not Allowed'; 411 = 'Length Required'; 413 = 'Payload Too Large'; 415 = 'Unsupported Media Type'; 431 = 'Request Header Fields Too Large'; 500 = 'Internal Server Error' }[$code]
    $head = "HTTP/1.1 $code $reason`r`nContent-Type: $type`r`nContent-Length: " + $body.Length +
        "`r`nCache-Control: no-store`r`nX-Content-Type-Options: nosniff`r`nX-Frame-Options: DENY`r`nContent-Security-Policy: frame-ancestors 'none'`r`nReferrer-Policy: no-referrer`r`nConnection: close`r`n`r`n"
    $hb = [Text.Encoding]::ASCII.GetBytes($head)
    $stream.Write($hb, 0, $hb.Length)
    $stream.Write($body, 0, $body.Length)
}
function Send-Json($stream, [int]$code, $obj) {
    $json = ConvertTo-Json -InputObject $obj -Depth 8 -Compress
    Send-Response $stream $code 'application/json; charset=utf-8' ($Utf8.GetBytes($json))
}
function Read-Request($stream) {
    # ヘッダの終わり（空行）まで読む。締め切りと大きさの上限を置く。ヘッダと一緒に読めた本文の先頭も返す
    $buf = New-Object byte[] $MaxHeaderBytes
    $len = 0
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($len -lt $MaxHeaderBytes) {
        if ($sw.ElapsedMilliseconds -gt $HeaderDeadlineMs) { return $null }
        try { $n = $stream.Read($buf, $len, $MaxHeaderBytes - $len) } catch { return $null }
        if ($n -le 0) { return $null }
        $len += $n
        $text = [Text.Encoding]::ASCII.GetString($buf, 0, $len)   # 1 バイト = 1 文字なので位置はバイトと同じ
        $end = $text.IndexOf("`r`n`r`n")
        if ($end -ge 0) {
            $rest = New-Object byte[] ($len - $end - 4)
            [Array]::Copy($buf, $end + 4, $rest, 0, $rest.Length)
            return @{ head = $text.Substring(0, $end); rest = $rest }
        }
    }
    return 'TOO_LARGE'
}
function Read-Body($stream, [byte[]]$rest, [int]$length) {
    $body = New-Object byte[] $length
    $got = [Math]::Min($rest.Length, $length)
    [Array]::Copy($rest, 0, $body, 0, $got)
    while ($got -lt $length) {
        $n = $stream.Read($body, $got, $length - $got)
        if ($n -le 0) { throw '本文が途中で切れました' }
        $got += $n
    }
    return $Utf8.GetString($body)
}

# ---------------------------------------------------------------- 起動
$listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $Port)
try { $listener.Start() } catch {
    Write-Host ('ポート {0} が使えません。すでに起動しているか、別のツールが使っています。' -f $Port) -ForegroundColor Red
    # 使っているのが本物のこのツールとは限らないので、前の URL を開くようには勧めない
    Write-Host 'このツールの黒い窓がほかに開いていれば、その窓を閉じてから bat を開き直してください。' -ForegroundColor Yellow
    Write-Host '黒い窓が無いのにこう出る場合は、ほかのプログラムがこのポートを使っています。そのまま URL を開かないでください。' -ForegroundColor Yellow
    exit 1
}

if ($Mock) {
    $o =[IO.File]::ReadAllText((Join-Path $MockDir 'me.json'), $Utf8) | ConvertFrom-Json
    $Me.id = [string]$o.id; $Me.displayName = [string]$o.displayName
} else {
    try {
        if (-not (Get-Module -ListAvailable -Name Microsoft.Graph.Authentication)) {
            Write-Host 'Microsoft.Graph.Authentication を入れます（初回だけ。管理者権限は要りません）' -ForegroundColor Yellow
            if (-not (Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue)) {
                Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Scope CurrentUser -Force | Out-Null
            }
            Install-Module -Name Microsoft.Graph.Authentication -Scope CurrentUser -Force -AllowClobber -Repository PSGallery
        }
        Import-Module Microsoft.Graph.Authentication
        Write-Host 'サインインの窓が開きます。出てこなければタスクバーやほかの窓の裏を確かめてください。' -ForegroundColor Yellow
        Write-Host '「管理者の承認が必要」と出たら、承認の依頼は送らずに窓を閉じてください。' -ForegroundColor Yellow
        # Process：サインインの状態をこの窓の中だけに持つ（ディスクに残さない）
        Connect-MgGraph -Scopes 'Chat.Read', 'User.Read' -ContextScope Process -NoWelcome
        $o = (Invoke-GraphJson 'v1.0/me?$select=id,displayName') | ConvertFrom-Json
        $Me.id = [string]$o.id; $Me.displayName = [string]$o.displayName
        if (-not $Me.id) { throw '自分の情報（/me）が取れませんでした' }
    } catch {
        $listener.Stop()
        Write-Host ''
        Write-Host ('サインインできませんでした: ' + (Get-Short $_.Exception.Message 300)) -ForegroundColor Red
        Write-Host '・窓を閉じた／キャンセルした場合は、もう一度 bat を開いてください。' -ForegroundColor Yellow
        Write-Host '・「管理者の承認が必要」と出た場合、このアカウントでは使えません（依頼は送らないでください）。' -ForegroundColor Yellow
        exit 1
    }
}

$url = $Origin + '/'
Write-Host ''
Write-Host ('Teams ナレッジ化ツール: {0}{1}' -f $url, $(if ($Mock) { '（Mock：Graph を呼びません）' } else { '' })) -ForegroundColor Cyan
Write-Host ('画面を閉じてしまったら、次の URL をブラウザで開いてください（この窓を閉じると止まります）:') -ForegroundColor Cyan
Write-Host ($url + '?k=' + $Key)
if ($KeyFile) { [IO.File]::WriteAllText($KeyFile, $Key, $Utf8) }   # テスト用
if (-not $NoBrowser) { Start-Process ($url + '?k=' + $Key) }

try {
    while ($true) {
        if (-not $listener.Pending()) { Start-Sleep -Milliseconds 100; continue }
        $client = $listener.AcceptTcpClient()
        try {
            $client.ReceiveTimeout = 1000
            $client.SendTimeout = 10000
            $stream = $client.GetStream()
            $req = Read-Request $stream
            if ($null -eq $req) { continue }
            if ($req -eq 'TOO_LARGE') { Send-Json $stream 431 @{ ok = $false; error = 'ヘッダが大きすぎます' }; continue }
            $lines = $req.head -split "`r`n"
            $hdr = @{}
            foreach ($h in ($lines | Select-Object -Skip 1)) {
                $ci = $h.IndexOf(':')
                if ($ci -gt 0) { $hdr[$h.Substring(0, $ci).Trim().ToLowerInvariant()] = $h.Substring($ci + 1).Trim() }
            }
            $parts = $lines[0] -split ' '
            if ($parts.Count -lt 3) { Send-Json $stream 400 @{ ok = $false; error = '要求の形が違います' }; continue }
            $method = $parts[0]; $target = $parts[1]
            if ([string]$hdr['host'] -ne ('127.0.0.1:' + $Port)) { Send-Json $stream 403 @{ ok = $false; error = 'Host が違います' }; continue }
            if ($method -ne 'GET' -and $method -ne 'POST') { Send-Json $stream 405 @{ ok = $false; error = 'GET と POST だけ受けます' }; continue }
            $path = $target
            $qi = $target.IndexOf('?')
            if ($qi -ge 0) { $path = $target.Substring(0, $qi) }

            # 画面（/ と /index.html の GET）以外はすべて検査する（許可リスト）。パスは大文字小文字を区別して比べる（-ceq）。
            # 検査の入口とルートの判定で比べ方が違うと、/API/chats のような書き方で検査だけ飛ばせてしまう
            $isPage = $method -ceq 'GET' -and ($path -ceq '/' -or $path -ceq '/index.html')
            if (-not $isPage) {
                # ほかのサイトからの要求と、合言葉の無い要求は断る。POST は Origin が自分で、本文が JSON のものだけ
                $site = [string]$hdr['sec-fetch-site']
                if ($site -and $site -ne 'same-origin') { Send-Json $stream 403 @{ ok = $false; error = 'ほかのサイトからの要求は受けません' }; continue }
                if ([string]$hdr['x-key'] -cne $Key) { Send-Json $stream 403 @{ ok = $false; error = 'NoKey' }; continue }
                if ($method -eq 'POST' -and [string]$hdr['origin'] -ne $Origin) { Send-Json $stream 403 @{ ok = $false; error = 'Origin が違います' }; continue }
            }
            try {
                if ($isPage) {
                    Send-Response $stream 200 'text/html; charset=utf-8' ([IO.File]::ReadAllBytes($Html))
                } elseif ($method -ceq 'GET' -and $path -ceq '/api/chats') {
                    Send-Json $stream 200 (Get-Chats)
                } elseif ($method -ceq 'POST' -and $path -ceq '/api/fetch') {
                    if ([string]$hdr['content-type'] -notmatch '^application/json') { Send-Json $stream 415 @{ ok = $false; error = 'JSON だけ受けます' }; continue }
                    $cl = 0
                    if (-not [int]::TryParse([string]$hdr['content-length'], [ref]$cl)) { Send-Json $stream 411 @{ ok = $false; error = 'Content-Length がありません' }; continue }
                    if ($cl -le 0 -or $cl -gt $MaxBodyBytes) { Send-Json $stream 413 @{ ok = $false; error = '本文の大きさが違います' }; continue }
                    $client.ReceiveTimeout = 5000
                    $b = (Read-Body $stream $req.rest $cl) | ConvertFrom-Json
                    $chatId = [string]$b.chatId; $mode = [string]$b.mode
                    if ($mode -ne 'full' -and $mode -ne 'delta') { Send-Json $stream 400 @{ ok = $false; error = 'mode は full か delta' }; continue }
                    if (-not $KnownChats.ContainsKey($chatId)) { Send-Json $stream 400 @{ ok = $false; error = '一覧に無いチャットです。「一覧を更新」してから選んでください' }; continue }
                    try { $res = Get-Messages $chatId $mode }
                    catch {
                        $res = [ordered]@{ ok = $false; status = (Get-ErrStatus $_); code = (Get-ErrCode $_); error = (Get-Short $_.Exception.Message 200) }
                        Write-Log ('取得に失敗: {0}（{1} {2}）' -f $KnownChats[$chatId].name, $res.status, $res.code) 'Red'
                    }
                    Send-Json $stream 200 $res
                } elseif ($method -ceq 'GET' -and $path -ceq '/api/raws') {
                    Send-Json $stream 200 (Get-RawList)
                } elseif ($method -ceq 'GET' -and $path.StartsWith('/api/raw/', [StringComparison]::Ordinal)) {
                    $name = [Uri]::UnescapeDataString($path.Substring(9))
                    # 区切り文字を含まない名前で、正規化したパスの親が data/raw そのものであるときだけ配る（名前の中の .. は理由にしない）
                    $file = $null
                    if ($name -match '^raw_[^/\\:]+\.json$') {
                        try { $full = [IO.Path]::GetFullPath((Join-Path $RawDir $name)) } catch { $full = $null }
                        if ($full -and [IO.Path]::GetDirectoryName($full) -eq [IO.Path]::GetFullPath($RawDir)) { $file = $full }
                    }
                    if (-not $file -or -not (Test-Path -LiteralPath $file -PathType Leaf)) { Send-Json $stream 404 @{ ok = $false; error = 'ありません' }; continue }
                    Send-Response $stream 200 'application/json; charset=utf-8' ([IO.File]::ReadAllBytes($file))
                } else {
                    Send-Json $stream 404 @{ ok = $false; error = 'ありません' }
                }
            } catch {
                $msg = Get-Short $_.Exception.Message 300
                Write-Log ('失敗: ' + $msg) 'Red'
                Send-Json $stream 500 @{ ok = $false; error = $msg }
            }
        } catch {
            Write-Log ('接続の処理で失敗: ' + (Get-Short $_.Exception.Message 200)) 'Yellow'
        } finally {
            $client.Close()
        }
    }
} finally {
    $listener.Stop()
    if (-not $Mock) { try { Disconnect-MgGraph | Out-Null } catch { } }
}
