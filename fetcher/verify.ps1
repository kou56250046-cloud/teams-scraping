# Teams の会話を Graph で読めるかの検証（V4〜V6）。読み取りだけ。
# 件数・種別・日付の範囲・成否だけを出し、会話名・本文・人名は出さない。
# 使い方（Windows PowerShell 5.1）:
#   powershell -ExecutionPolicy Bypass -File verify.ps1 [-Install] [-ChatIndex 0] [-Channels]
#   -Install   足りないモジュールを CurrentUser にインストールする（管理者権限は要らない）
#   -ChatIndex V5 で読むチャット。最後に更新された順の何番目か（0 = いちばん新しい）
#   -Channels  V6（チャネル）も試す。管理者の同意が要る権限なので止まる見込みが高い
param(
    [switch]$Install,
    [int]$ChatIndex = 0,
    [int]$DeltaDays = 7,
    [int]$MaxPages = 400,
    [switch]$Channels
)
$ErrorActionPreference = 'Stop'
$results = [ordered]@{}

function Write-Step([string]$id, [string]$ok, [string]$msg) {
    $results[$id] = '{0}  {1}' -f $ok, $msg
    $color = 'Green'
    if ($ok -eq 'NG') { $color = 'Red' } elseif ($ok -eq '--') { $color = 'Yellow' }
    Write-Host ('[{0}] {1}  {2}' -f $id, $ok, $msg) -ForegroundColor $color
}

function Get-ShortError($e) {
    $m = [string]$e.Exception.Message
    if ($m.Length -gt 200) { $m = $m.Substring(0, 200) + '…' }
    return $m -replace '\s+', ' '
}

function Assert-Module([string]$name) {
    if (Get-Module -ListAvailable -Name $name) { return $true }
    if (-not $Install) { return $false }
    if (-not (Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue)) {
        Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Scope CurrentUser -Force | Out-Null
    }
    Install-Module -Name $name -Scope CurrentUser -Force -AllowClobber -Repository PSGallery
    return [bool](Get-Module -ListAvailable -Name $name)
}

function Get-Counts($items, [string]$prop) {
    $g = $items | Group-Object -Property $prop | Sort-Object Count -Descending
    return ($g | ForEach-Object { '{0}={1}' -f $_.Name, $_.Count }) -join ', '
}

# nextLink を最後まで（または MaxPages まで）たどって value を集める
function Get-AllPages([string]$uri, [int]$max) {
    $items = New-Object System.Collections.ArrayList
    $pages = 0
    $next = $uri
    while ($next -and $pages -lt $max) {
        $r = Invoke-MgGraphRequest -Method GET -Uri $next
        foreach ($v in @($r.value)) { [void]$items.Add($v) }
        $pages++
        $next = $r['@odata.nextLink']
    }
    return [pscustomobject]@{ Items = $items; Pages = $pages; Complete = (-not $next) }
}

function ConvertTo-Utc($v) {
    if ($null -eq $v -or $v -eq '') { return $null }
    if ($v -is [datetime]) { return $v.ToUniversalTime() }
    return ([datetime]::Parse([string]$v, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal))
}

function Format-Day($d) { if ($null -eq $d) { return '?' } return $d.ToLocalTime().ToString('yyyy-MM-dd') }

Write-Host ('PowerShell {0}' -f $PSVersionTable.PSVersion)

# ---------------------------------------------------------------- V4 サインインとチャットの一覧
$chats = @()
try {
    if (-not (Assert-Module 'Microsoft.Graph.Authentication')) { throw 'モジュール Microsoft.Graph.Authentication がありません。-Install を付けて実行してください' }
    Import-Module Microsoft.Graph.Authentication
    Write-Host 'サインインの窓が開きます。出てこなければタスクバーやほかの窓の裏を確かめてください' -ForegroundColor Yellow
    Write-Host '「管理者の承認が必要」と出たら、承認の依頼は送らずに窓を閉じてください（V4 は NG として記録されます）' -ForegroundColor Yellow
    Connect-MgGraph -Scopes 'Chat.Read', 'User.Read' -NoWelcome
    $ctx = Get-MgContext
    Write-Host ('      付与された権限: {0}' -f (($ctx.Scopes | Sort-Object) -join ' '))
    $meId = $null
    try {
        $meId = (Invoke-MgGraphRequest -Method GET -Uri 'v1.0/me?$select=id').id
        Write-Step 'V4me' 'OK' '自分の id が取れた（User.Read）'
    } catch { Write-Step 'V4me' 'NG' (Get-ShortError $_) }
    $p = Get-AllPages 'v1.0/me/chats?$expand=members&$top=50' 40
    $chats = @($p.Items | ForEach-Object {
        $mem = @($_.members)
        [pscustomobject]@{
            Id = $_.id; Type = $_.chatType; Updated = (ConvertTo-Utc $_.lastUpdatedDateTime)
            Members = $mem.Count
            NoUserId = @($mem | Where-Object { -not $_.userId }).Count
            Mine = @($mem | Where-Object { $meId -and $_.userId -eq $meId }).Count
            HasTopic = [bool]$_.topic
        }
    } | Sort-Object Updated -Descending)
    if ($meId) {
        $one = @($chats | Where-Object { $_.Mine -eq 1 }).Count
        $noUid = ($chats | Measure-Object -Property NoUserId -Sum).Sum
        $ok = 'OK'; if ($one -ne $chats.Count) { $ok = 'NG' }
        Write-Step 'V4mem' $ok ('参加者つきの一覧: 自分がちょうど 1 人いるチャット {0} / {1} 件。userId の無い参加者 {2} 人。名前（topic）の無いチャット {3} 件' -f $one, $chats.Count, $noUid, @($chats | Where-Object { -not $_.HasTopic }).Count)
    }
    $tail = ''; if (-not $p.Complete) { $tail = '（40 ページで打ち切り。実際はもっと多い）' }
    Write-Step 'V4' 'OK' ('チャット {0} 件{1}。種別: {2}。最後の更新: {3}' -f $chats.Count, $tail, (Get-Counts $chats 'Type'), (Format-Day $chats[0].Updated))
    Write-Host '      新しい順の上位 10 件（番号・種別・最後の更新日。名前は出しません）:'
    for ($i = 0; $i -lt [Math]::Min(10, $chats.Count); $i++) {
        Write-Host ('        {0,2}  {1,-9} {2}' -f $i, $chats[$i].Type, (Format-Day $chats[$i].Updated))
    }
} catch {
    Write-Step 'V4' 'NG' (Get-ShortError $_)
}

# ---------------------------------------------------------------- V5 1 つのチャットのメッセージを全件・差分
if ($chats.Count -gt $ChatIndex) {
    $c = $chats[$ChatIndex]
    try {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $p = Get-AllPages ('v1.0/chats/{0}/messages?$top=50' -f $c.Id) $MaxPages
        $sw.Stop()
        $ms = @($p.Items)
        $rows = @($ms | ForEach-Object {
            [pscustomobject]@{
                Type     = $_.messageType
                Created  = (ConvertTo-Utc $_.createdDateTime)
                Modified = (ConvertTo-Utc $_.lastModifiedDateTime)
                Deleted  = [bool]$_.deletedDateTime
                Edited   = [bool]$_.lastEditedDateTime
                Mentions = @($_.mentions).Count
                Attach   = @($_.attachments).Count
                Format   = $_.body.contentType
                Sender   = $(if ($_.from -and $_.from.user) { $_.from.user.id } elseif ($_.from -and $_.from.application) { 'app' } else { '' })
            }
        })
        $user = @($rows | Where-Object { $_.Type -eq 'message' })
        $created = @($rows | Where-Object { $_.Created } | Sort-Object Created)
        $oldest = $null; $newest = $null
        if ($created.Count -gt 0) { $oldest = $created[0].Created; $newest = $created[-1].Created }
        $noDate = @($rows | Where-Object { -not $_.Created }).Count
        $senders = @($user | Where-Object { $_.Sender -and $_.Sender -ne 'app' } | Select-Object -ExpandProperty Sender -Unique).Count
        $ok = 'OK'; $tail = '最後まで取得'
        if (-not $p.Complete) { $ok = 'NG'; $tail = ('{0} ページで打ち切り（-MaxPages を増やす）' -f $MaxPages) }
        Write-Step 'V5a' $ok ('チャット #{0}（{1}）: {2} 件・{3} ページ・{4:N1} 秒・{5}。最古 {6}・最新 {7}。日時なし {8} 件' -f $ChatIndex, $c.Type, $ms.Count, $p.Pages, $sw.Elapsed.TotalSeconds, $tail, (Format-Day $oldest), (Format-Day $newest), $noDate)
        Write-Host ('      種別: {0}' -f (Get-Counts $rows 'Type'))
        Write-Host ('      発言 {0} 件のうち: 削除 {1}・編集 {2}・メンション付き {3}・添付付き {4}。発言者 {5} 人' -f $user.Count, @($user | Where-Object Deleted).Count, @($user | Where-Object Edited).Count, @($user | Where-Object { $_.Mentions -gt 0 }).Count, @($user | Where-Object { $_.Attach -gt 0 }).Count, $senders)
        Write-Host ('      本文の形式: {0}' -f (Get-Counts $user 'Format'))
        if ($ms.Count -gt 0) { Write-Host ('      メッセージの項目名: {0}' -f ((@($ms[0].Keys) | Sort-Object) -join ', ')) }

        # 差分：lastModifiedDateTime で絞った件数が、全件のうち同じ期間に変わったものと一致するか
        $since = (Get-Date).ToUniversalTime().AddDays(-$DeltaDays)
        $sinceText = $since.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
        $q = 'v1.0/chats/{0}/messages?$top=50&$orderby=lastModifiedDateTime%20desc&$filter=lastModifiedDateTime%20gt%20{1}' -f $c.Id, $sinceText
        $d = Get-AllPages $q $MaxPages
        $expect = @($rows | Where-Object { $_.Modified -and $_.Modified -gt $since }).Count
        $ok = 'OK'; if ($d.Items.Count -ne $expect) { $ok = 'NG' }
        Write-Step 'V5b' $ok ('差分（直近 {0} 日に変わった分）: 絞り込みで {1} 件、全件から数えると {2} 件' -f $DeltaDays, $d.Items.Count, $expect)

        # 文字列のまま受け取ったとき、日時が Graph の ISO 文字列のまま残るか（raw に /Date(…)/ が入らないため）
        $json = Invoke-MgGraphRequest -Method GET -Uri ('v1.0/chats/{0}/messages?$top=5' -f $c.Id) -OutputType Json
        $o = $json | ConvertFrom-Json
        $vals = @(@($o.value) | ForEach-Object { $_.createdDateTime; $_.lastModifiedDateTime })
        $str = @($vals | Where-Object { $_ -is [string] -and $_ -match '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?Z$' }).Count
        $back = (@($o.value) | Select-Object -First 1 | ConvertTo-Json -Depth 20 -Compress)
        $ok = 'OK'; if ($str -ne $vals.Count -or $vals.Count -eq 0 -or $back -match '\\/Date\(') { $ok = 'NG' }
        $types = (@($vals | ForEach-Object { $_.GetType().Name }) | Sort-Object -Unique) -join ','
        Write-Step 'V5c' $ok ('-OutputType Json: 日時 {0} 個のうち ISO の文字列 {1} 個（型: {2}）。書き戻しに /Date( が {3}' -f $vals.Count, $str, $types, $(if ($back -match '\\/Date\(') { '入る' } else { '入らない' }))
    } catch {
        Write-Step 'V5' 'NG' (Get-ShortError $_)
    }
} else {
    Write-Step 'V5' '--' ('V4 が通らなかったか、チャットが {0} 件以下なので飛ばしました' -f $ChatIndex)
}

# ---------------------------------------------------------------- V6 チャネル（任意）
if (-not $Channels) {
    Write-Step 'V6' '--' '-Channels を付けていないので飛ばしました'
} else {
    $team = $null; $chan = $null
    try {
        Connect-MgGraph -Scopes 'Chat.Read', 'Team.ReadBasic.All', 'Channel.ReadBasic.All' -NoWelcome
        $teams = @((Invoke-MgGraphRequest -Method GET -Uri 'v1.0/me/joinedTeams?$select=id').value)
        if ($teams.Count -gt 0) {
            $team = $teams[0].id
            $cs = @((Invoke-MgGraphRequest -Method GET -Uri ('v1.0/teams/{0}/channels?$select=id,membershipType' -f $team)).value)
            if ($cs.Count -gt 0) { $chan = $cs[0].id }
            Write-Step 'V6a' 'OK' ('参加しているチーム {0} 件。1 件目のチャネル {1} 本' -f $teams.Count, $cs.Count)
        } else {
            Write-Step 'V6a' 'OK' '参加しているチームが 0 件'
        }
    } catch {
        Write-Step 'V6a' 'NG' (Get-ShortError $_)
    }
    if ($chan) {
        try {
            Write-Host 'チャネルのメッセージ用のサインインです。「管理者の承認が必要」と出たら、承認の依頼は送らずに窓を閉じてください' -ForegroundColor Yellow
            Connect-MgGraph -Scopes 'Chat.Read', 'Team.ReadBasic.All', 'Channel.ReadBasic.All', 'ChannelMessage.Read.All' -NoWelcome
            $base = 'v1.0/teams/{0}/channels/{1}/messages' -f $team, $chan
            $m = @((Invoke-MgGraphRequest -Method GET -Uri ($base + '?$top=50')).value)
            $rep = '-'
            if ($m.Count -gt 0) { $rep = @((Invoke-MgGraphRequest -Method GET -Uri ('{0}/{1}/replies?$top=50' -f $base, $m[0].id)).value).Count }
            Write-Step 'V6b' 'OK' ('1 本目のチャネルの親メッセージ {0} 件（1 ページ分）。1 件目の返信 {1} 件' -f $m.Count, $rep)
        } catch {
            Write-Step 'V6b' 'NG' (Get-ShortError $_)
        }
    }
}

Write-Host ''
Write-Host 'V5a の件数と最古の日付が、Teams で同じチャット（V4 の一覧の同じ番号）を遡ったときと合うかを確かめてください。'
Write-Host '---- 結果（この枠の中だけを共有してください）----'
$results.GetEnumerator() | ForEach-Object { Write-Host ('{0}: {1}' -f $_.Key, $_.Value) }
