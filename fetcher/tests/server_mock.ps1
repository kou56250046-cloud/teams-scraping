# server.ps1 をダミー（-Mock）で起動し、配信・検査・取得・保存・取得記録を確かめる。サインインしない。実データの data/ には触れない。
# 使い方: powershell -ExecutionPolicy Bypass -File fetcher/tests/server_mock.ps1
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$server = Join-Path $here '..\server.ps1'
$mockDir = Join-Path $here '..\mock'
$port = 8798
$tmp = Join-Path $env:TEMP ('teams-scraping-test-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
$data = Join-Path $tmp 'data'
$keyFile = Join-Path $tmp 'key.txt'
[void](New-Item -ItemType Directory -Path $tmp)
$utf8 = New-Object System.Text.UTF8Encoding $false
$base = 'http://127.0.0.1:' + $port

$p = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $server, '-Mock', '-NoBrowser', '-Port', $port, '-DataDir', $data, '-KeyFile', $keyFile)
$fail = 0
function Test-Case([string]$name, [scriptblock]$f) {
    try { $ok = & $f } catch { $ok = $false; $name = $name + ' … ' + $_.Exception.Message }
    if ($ok) { Write-Host ('OK  ' + $name) } else { Write-Host ('NG  ' + $name) -ForegroundColor Red; $script:fail++ }
}
function New-Req([string]$method, [string]$path, [hashtable]$h, [string]$body) {
    $req = [System.Net.HttpWebRequest]::Create($base + $path)
    $req.Method = $method
    $req.Timeout = 60000
    if ($h) {
        foreach ($k in $h.Keys) {
            if ($k -eq 'Host') { $req.Host = $h[$k] }
            elseif ($k -eq 'Content-Type') { $req.ContentType = $h[$k] }
            else { $req.Headers.Add($k, $h[$k]) }
        }
    }
    if ($body) {
        $b = $utf8.GetBytes($body)
        $req.ContentLength = $b.Length
        $s = $req.GetRequestStream(); $s.Write($b, 0, $b.Length); $s.Close()
    }
    return $req
}
function Read-Res($res) {
    $sr = New-Object System.IO.StreamReader($res.GetResponseStream(), $utf8)
    $body = $sr.ReadToEnd()
    $r = @{ code = [int]$res.StatusCode; body = $body; type = $res.ContentType }
    $res.Close()
    return $r
}
function Invoke-Req([string]$method, [string]$path, [hashtable]$h, [string]$body) {
    $req = New-Req $method $path $h $body
    try { $res = $req.GetResponse() } catch [System.Net.WebException] { $res = $_.Exception.Response }
    return Read-Res $res
}
function Get-Api([string]$path) { return Invoke-Req 'GET' $path @{ 'X-Key' = $script:key } $null }
function Post-Fetch([string]$chatId, [string]$mode) {
    $r = Invoke-Req 'POST' '/api/fetch' @{ 'X-Key' = $script:key; 'Origin' = $base; 'Content-Type' = 'application/json' } ((@{ chatId = $chatId; mode = $mode }) | ConvertTo-Json -Compress)
    return ($r.body | ConvertFrom-Json)
}
function Get-RawFiles { if (Test-Path (Join-Path $data 'raw')) { return @(Get-ChildItem (Join-Path $data 'raw') -Filter '*.json') } return @() }
function Read-Raw([string]$name) { return [IO.File]::ReadAllText((Join-Path (Join-Path $data 'raw') $name), $utf8) }
function Read-State { return ([IO.File]::ReadAllText((Join-Path $data 'state.json'), $utf8) | ConvertFrom-Json) }
$MEET = '19:mock-meeting@thread.v2'; $ONE = '19:mock-oneonone@unq.gbl.spaces'; $G5 = '19:mock-group5@thread.v2'; $FAILCHAT = '19:mock-fail@thread.v2'

try {
    $up = $false
    for ($i = 0; $i -lt 60 -and -not $up; $i++) {
        Start-Sleep -Milliseconds 250
        if (Test-Path $keyFile) { try { $c = New-Object System.Net.Sockets.TcpClient('127.0.0.1', $port); $c.Close(); $up = $true } catch { } }
    }
    $key = [IO.File]::ReadAllText($keyFile, $utf8)
    Test-Case '起動して 127.0.0.1 で待ち受ける' { $up -and $key.Length -eq 64 }
    Test-Case '/ でツール本体を返す' { $r = Invoke-Req 'GET' '/' $null $null; $r.code -eq 200 -and $r.type -match 'text/html' -and $r.body -match 'Teams 会話ナレッジ化ツール' }

    # 検査（AC19・AC22）
    Test-Case '合言葉なしの /api は 403' { (Invoke-Req 'GET' '/api/chats' $null $null).code -eq 403 }
    Test-Case '合言葉が違えば 403' { (Invoke-Req 'GET' '/api/chats' @{ 'X-Key' = ('0' * 64) } $null).code -eq 403 }
    Test-Case 'Host が違えば 403' { (Invoke-Req 'GET' '/api/chats' @{ 'X-Key' = $key; Host = 'evil.example:' + $port } $null).code -eq 403 }
    Test-Case 'Host が localhost でも 403（127.0.0.1 だけ）' { (Invoke-Req 'GET' '/' @{ Host = 'localhost:' + $port } $null).code -eq 403 }
    Test-Case 'ほかのサイトからの要求は 403' { (Invoke-Req 'GET' '/api/chats' @{ 'X-Key' = $key; 'Sec-Fetch-Site' = 'cross-site' } $null).code -eq 403 }
    Test-Case 'POST で Origin が無ければ 403' { (Invoke-Req 'POST' '/api/fetch' @{ 'X-Key' = $key; 'Content-Type' = 'application/json' } '{}').code -eq 403 }
    Test-Case 'POST で Origin が違えば 403' { (Invoke-Req 'POST' '/api/fetch' @{ 'X-Key' = $key; 'Origin' = 'http://evil.example'; 'Content-Type' = 'application/json' } '{}').code -eq 403 }
    Test-Case 'POST で JSON でなければ 415' { (Invoke-Req 'POST' '/api/fetch' @{ 'X-Key' = $key; 'Origin' = $base; 'Content-Type' = 'text/plain' } '{}').code -eq 415 }
    Test-Case 'GET と POST 以外は 405' { (Invoke-Req 'PUT' '/' $null $null).code -eq 405 }
    Test-Case 'data/ と fetcher/ は配らない（合言葉なしは 403、ありでも 404）' {
        $ok = $true
        foreach ($u in '/data/state.json', '/fetcher/server.ps1', '/samples/raw_sample_group.json') { $ok = $ok -and (Invoke-Req 'GET' $u $null $null).code -eq 403 -and (Get-Api $u).code -eq 404 }
        $ok
    }
    Test-Case '大文字のパスでも検査を飛ばせない（/API/chats・/Api/raws・POST /API/fetch）' {
        (Invoke-Req 'GET' '/API/chats' $null $null).code -eq 403 -and (Invoke-Req 'GET' '/Api/raws' $null $null).code -eq 403 -and
        (Invoke-Req 'POST' '/API/fetch' @{ 'Content-Type' = 'application/json' } ('{"chatId":"' + $MEET + '","mode":"full"}')).code -eq 403 -and
        (Get-Api '/API/chats').code -eq 404
    }
    Test-Case 'ファイル名に使う会話名から . ・制御文字・絵文字を除く（30 字で切ってもサロゲートを割らない）' {
        $ast = [Management.Automation.Language.Parser]::ParseFile($server, [ref]$null, [ref]$null)
        $fn = $ast.Find({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq 'Get-SafeName' }, $true)
        Invoke-Expression $fn.Extent.Text
        $a = Get-SafeName '進捗...会議'
        $b = Get-SafeName (('a' * 29) + [char]::ConvertFromUtf32(0x1F600) + 'b')
        $c = Get-SafeName ('x' + [char]27 + '[2J' + 'y')
        $a -eq '進捗_会議' -and -not $a.Contains('.') -and -not ($b.ToCharArray() | Where-Object { [char]::IsSurrogate($_) }) -and $c -eq 'x_2Jy' -and (Get-SafeName '...') -eq 'chat'
    }

    # 一覧（AC5）
    $chats = $null
    Test-Case '一覧を新しい順に返し、名前の決め方が仕様どおり' {
        $r = Get-Api '/api/chats'; $script:chats = ($r.body | ConvertFrom-Json)
        $n = @{}; foreach ($c in $chats.chats) { $n[$c.id] = $c }
        $order = @($chats.chats | ForEach-Object { $_.updated })
        $r.code -eq 200 -and @($chats.chats).Count -eq 4 -and
        $n[$ONE].name -eq '青木 PM' -and $n[$ONE].type -eq '1on1' -and
        $n[$G5].name -eq '青木 PM、井上 開発、上田 テスト ほか 1 人' -and
        $n[$MEET].name -eq '週次進捗会議（モック）' -and $n[$MEET].type -eq 'meeting' -and
        $n[$FAILCHAT].name -eq 'いつも失敗するグループ' -and
        (($order -join '|') -eq ((@($order | Sort-Object -Descending)) -join '|'))
    }
    Test-Case '一覧に無いチャットは 400' { (Invoke-Req 'POST' '/api/fetch' @{ 'X-Key' = $key; 'Origin' = $base; 'Content-Type' = 'application/json' } '{"chatId":"19:nope@thread.v2","mode":"full"}').code -eq 400 }
    Test-Case 'mode が違えば 400' { (Invoke-Req 'POST' '/api/fetch' @{ 'X-Key' = $key; 'Origin' = $base; 'Content-Type' = 'application/json' } ('{"chatId":"' + $MEET + '","mode":"all"}')).code -eq 400 }

    # 全件（AC11・AC12）
    $full = $null
    Test-Case '全件取得で raw が保存され reachedTop:true・stopReason:top' {
        $script:full = Post-Fetch $MEET 'full'
        $j = (Read-Raw $full.file) | ConvertFrom-Json
        $full.ok -and $full.count -eq 10 -and $j.meta.source -eq 'graph' -and $j.meta.reachedTop -eq $true -and $j.meta.stopReason -eq 'top' -and
        $j.meta.mode -eq 'full' -and $j.meta.conversationKey -eq $MEET -and $j.meta.conversationType -eq 'meeting' -and @($j.messages).Count -eq 10
    }
    Test-Case '保存した日時が Graph の文字列と 1 文字も違わない（/Date( が無い）' {
        $text = Read-Raw $full.file
        $src = [IO.File]::ReadAllText((Join-Path $mockDir 'messages-meeting-p1.json'), $utf8) | ConvertFrom-Json
        $j = $text | ConvertFrom-Json
        $ok = -not $text.Contains('/Date(') -and $text[0] -ne [char]0xFEFF
        for ($i = 0; $i -lt 10; $i++) {
            $ok = $ok -and $j.messages[$i].createdDateTime -ceq $src.value[$i].createdDateTime -and $j.messages[$i].lastModifiedDateTime -ceq $src.value[$i].lastModifiedDateTime -and $j.messages[$i].id -ceq $src.value[$i].id
        }
        $ok -and $text.Contains('"createdDateTime":"2026-11-05T15:50:00.000Z"')
    }
    Test-Case '取得記録が更新される' { $s = Read-State; $s.chats.$MEET.maxModified -eq '2026-11-05T15:50:00.000Z' -and $s.chats.$MEET.lastFile -eq $full.file -and $s.chats.$MEET.lastFetchedAt }

    # 差分（AC6・AC7・AC12）
    Test-Case '差分で _delta の raw・stopReason:delta・since が前回の最新' {
        $d = Post-Fetch $MEET 'delta'
        $j = (Read-Raw $d.file) | ConvertFrom-Json
        $d.ok -and $d.file -match '_delta\.json$' -and $d.count -eq 3 -and $j.meta.reachedTop -eq $false -and $j.meta.stopReason -eq 'delta' -and
        $j.meta.since -eq '2026-11-05T15:50:00.000Z' -and (Read-State).chats.$MEET.maxModified -eq '2026-12-10T00:00:00.000Z'
    }
    Test-Case '取得記録が無いチャットは「新しい分だけ」でも全件' { $r = Post-Fetch $ONE 'delta'; $r.ok -and $r.mode -eq 'full' -and $r.count -eq 120 -and $r.pages -eq 3 }
    Test-Case '差分が 0 件ならファイルを作らない' { $before = (Get-RawFiles).Count; $r = Post-Fetch $ONE 'delta'; $r.ok -and $null -eq $r.file -and $r.count -eq 0 -and (Get-RawFiles).Count -eq $before }

    # 429・失敗（AC9）
    Test-Case '429 のあと待って続け、最後まで取れる' { $r = Post-Fetch $G5 'full'; $r.ok -and $r.count -eq 60 -and $r.pages -eq 2 }
    Test-Case '失敗したチャットは raw も取得記録も作らない' {
        $before = (Get-RawFiles).Count
        $r = Post-Fetch $FAILCHAT 'full'
        (-not $r.ok) -and $r.status -eq 500 -and $r.code -eq 'InternalServerError' -and (Get-RawFiles).Count -eq $before -and -not ((Read-State).chats.PSObject.Properties.Name -contains $FAILCHAT)
    }

    # 同時に 2 本（AC10）：順に処理され、ファイルも取得記録も壊れない
    Test-Case '同時に 2 本送っても順に処理され、raw が 2 つでき取得記録が読める' {
        $before = (Get-RawFiles).Count
        $h = @{ 'X-Key' = $key; 'Origin' = $base; 'Content-Type' = 'application/json' }
        $r1 = New-Req 'POST' '/api/fetch' $h ('{"chatId":"' + $MEET + '","mode":"full"}')
        $r2 = New-Req 'POST' '/api/fetch' $h ('{"chatId":"' + $G5 + '","mode":"full"}')
        $a1 = $r1.BeginGetResponse($null, $null); $a2 = $r2.BeginGetResponse($null, $null)
        $j1 = (Read-Res ($r1.EndGetResponse($a1))).body | ConvertFrom-Json
        $j2 = (Read-Res ($r2.EndGetResponse($a2))).body | ConvertFrom-Json
        $s = Read-State
        $j1.ok -and $j2.ok -and $j1.file -ne $j2.file -and (Get-RawFiles).Count -eq $before + 2 -and $s.chats.$MEET.lastFile -eq $j1.file -and $s.chats.$G5.lastFile -eq $j2.file
    }

    # 保存済みの一覧と読み出し（AC8）
    Test-Case '/api/raws が保存した raw を返す（.tmp は返さない）' {
        [IO.File]::WriteAllText((Join-Path (Join-Path $data 'raw') 'raw_half.json.tmp'), '{', $utf8)
        $l = ((Get-Api '/api/raws').body | ConvertFrom-Json).files
        @($l).Count -eq (Get-RawFiles).Count -and -not (@($l.name) -match '\.tmp$')
    }
    Test-Case '/api/raw/<名前> が中身をそのまま返す（日本語の名前も）' {
        $r = Get-Api ('/api/raw/' + [Uri]::EscapeDataString($full.file))
        $r.code -eq 200 -and $r.body -ceq (Read-Raw $full.file)
    }
    Test-Case '/api/raw でほかの場所は読めない' {
        (Get-Api '/api/raw/..%2Fstate.json').code -eq 404 -and (Get-Api '/api/raw/state.json').code -eq 404 -and (Get-Api '/api/raw/raw_half.json.tmp').code -eq 404
    }

    # 平らな配置（画面からダウンロードして 1 つのフォルダに並べた形）。-DataDir を渡さず、同じフォルダの data に保存されること
    $flat = Join-Path $tmp 'flat'
    [void](New-Item -ItemType Directory -Path $flat)
    Copy-Item -LiteralPath $server -Destination $flat
    Copy-Item -LiteralPath $mockDir -Destination (Join-Path $flat 'mock') -Recurse
    $tool = [IO.File]::ReadAllBytes((Join-Path $here '..\..\index.html'))
    [IO.File]::WriteAllBytes((Join-Path $flat 'teams-knowledge-tool.html'), $tool)
    [IO.File]::WriteAllText((Join-Path $flat 'index.html'), '<p>unrelated</p>', $utf8)
    $flatKey = Join-Path $tmp 'flat-key.txt'
    $fp = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $flat 'server.ps1'), '-Mock', '-NoBrowser', '-Port', ($port + 1), '-KeyFile', $flatKey)
    try {
        for ($i = 0; $i -lt 60 -and -not (Test-Path $flatKey); $i++) { Start-Sleep -Milliseconds 250 }
        Test-Case '平らな配置で teams-knowledge-tool.html を配り（index.html は配らない）、同じフォルダの data に保存する' {
            $fk = [IO.File]::ReadAllText($flatKey, $utf8)
            $fb = 'http://127.0.0.1:' + ($port + 1)
            $req = [System.Net.HttpWebRequest]::Create($fb + '/'); $page = Read-Res ($req.GetResponse())
            $req = [System.Net.HttpWebRequest]::Create($fb + '/api/chats'); $req.Headers.Add('X-Key', $fk); [void](Read-Res ($req.GetResponse()))
            $req = [System.Net.HttpWebRequest]::Create($fb + '/api/fetch'); $req.Method = 'POST'; $req.ContentType = 'application/json'; $req.Headers.Add('X-Key', $fk); $req.Headers.Add('Origin', $fb)
            $b = $utf8.GetBytes('{"chatId":"' + $MEET + '","mode":"full"}'); $req.ContentLength = $b.Length; $s = $req.GetRequestStream(); $s.Write($b, 0, $b.Length); $s.Close()
            $r = (Read-Res ($req.GetResponse())).body | ConvertFrom-Json
            $page.code -eq 200 -and $page.body -match 'Teams 会話ナレッジ化ツール' -and -not $page.body.Contains('unrelated') -and
            $r.ok -and (Test-Path -LiteralPath (Join-Path (Join-Path (Join-Path $flat 'data') 'raw') $r.file))
        }
    } finally { Stop-Process -Id $fp.Id -Force -ErrorAction SilentlyContinue }
    Test-Case 'teams-knowledge-tool.html が無い（index.html だけの）フォルダでは案内して止まる' {
        $bare = Join-Path $tmp 'bare'
        [void](New-Item -ItemType Directory -Path $bare)
        Copy-Item -LiteralPath $server -Destination $bare
        [IO.File]::WriteAllText((Join-Path $bare 'index.html'), '<p>unrelated</p>', $utf8)
        $out = Join-Path $tmp 'bare.txt'
        $q = Start-Process powershell.exe -PassThru -WindowStyle Hidden -RedirectStandardOutput $out -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $bare 'server.ps1'), '-Mock', '-NoBrowser', '-Port', ($port + 2))
        $null = $q.Handle
        $done = $q.WaitForExit(20000)
        $oem = [Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage)
        $done -and $q.ExitCode -eq 1 -and ([IO.File]::ReadAllText($out, $oem) -match 'teams-knowledge-tool\.html を置いてください')
    }

    # index.html に埋め込んだ server.ps1・bat が最新か（server.ps1 を直して node build.mjs を忘れると NG）
    Test-Case 'index.html の埋め込み（node build.mjs --check）が最新' {
        if (-not (Get-Command node -ErrorAction SilentlyContinue)) { Write-Host '    node が無いので飛ばした'; return $true }
        $o = & node (Join-Path $here '..\..\build.mjs') --check 2>&1
        if ($LASTEXITCODE -ne 0) { Write-Host ('    ' + ($o -join ' ')) }
        $LASTEXITCODE -eq 0
    }

    # 起動の失敗（AC3）
    Test-Case 'ポートが使用中なら案内して止まる' {
        $out = Join-Path $tmp 'second.txt'
        $q = Start-Process powershell.exe -PassThru -WindowStyle Hidden -RedirectStandardOutput $out -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $server, '-Mock', '-NoBrowser', '-Port', $port, '-DataDir', $data)
        $null = $q.Handle   # 先に触れておかないと、終わったあと ExitCode が空になる
        $done = $q.WaitForExit(20000)
        # リダイレクトした出力は OEM のコードページで書かれる
        $oem = [Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage)
        $done -and $q.ExitCode -eq 1 -and ([IO.File]::ReadAllText($out, $oem) -match 'すでに起動している')
    }
    Test-Case '127.0.0.1 以外では待ち受けない' {
        $ip = [System.Net.Dns]::GetHostAddresses([System.Net.Dns]::GetHostName()) | Where-Object { $_.AddressFamily -eq 'InterNetwork' -and $_.ToString() -ne '127.0.0.1' } | Select-Object -First 1
        if (-not $ip) { return $true }
        try { $c = New-Object System.Net.Sockets.TcpClient($ip.ToString(), $port); $c.Close(); $false } catch { $true }
    }
} finally {
    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 300
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
if ($fail) { Write-Host ('NG ' + $fail + ' 件') -ForegroundColor Red; exit 1 } else { Write-Host 'すべて通過' }
