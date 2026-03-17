param(
    [Parameter(Mandatory = $true)]
    [string[]]$InputFiles,

    [ValidateSet('trace', 'debug', 'info', 'warn', 'error', 'fatal')]
    [string]$MinSeverity = 'trace',

    [string]$Include = '',
    [string]$Exclude = '',
    [string]$From = '',
    [string]$To = '',
    [int]$Top = 10,
    [switch]$Json,

    [string]$RulesFile = '',
    [string[]]$AnomalyRegex = @(),

    [string]$ExportCsv = '',
    [string]$ExportHtml = '',

    [switch]$Watch,
    [int]$PollSeconds = 2,
    [int]$MaxWatchIterations = 0
)

$SeverityOrder = @{
    trace = 0
    debug = 1
    info  = 2
    warn  = 3
    error = 4
    fatal = 5
}

function Get-Severity([string]$line) {
    # Prefer explicit log levels if present.
    if ($line -match '(?i)\bFATAL\b') { return 'fatal' }
    if ($line -match '(?i)\bERROR\b') { return 'error' }
    if ($line -match '(?i)\bWARN(?:ING)?\b') { return 'warn' }
    if ($line -match '(?i)\bINFO\b') { return 'info' }
    if ($line -match '(?i)\bDEBUG\b') { return 'debug' }
    if ($line -match '(?i)\bTRACE\b') { return 'trace' }

    # Fallback heuristics for unstructured lines.
    if ($line -match '(?i)\b(fatal|critical|panic)\b') { return 'fatal' }
    if ($line -match '(?i)\b(error|exception|failed|failure|crash)\b') { return 'error' }
    if ($line -match '(?i)\b(warn|warning|deprecated)\b') { return 'warn' }
    if ($line -match '(?i)\binfo\b') { return 'info' }
    if ($line -match '(?i)\bdebug\b') { return 'debug' }
    if ($line -match '(?i)\btrace\b') { return 'trace' }
    return 'info'
}

function Get-Source([string]$line) {
    if ($line -match '\[([^\]]+)\]') { return $matches[1] }
    if ($line -match '\b([a-zA-Z_][\w$]*(?:\.[a-zA-Z_][\w$]*)+)\b') { return $matches[1] }
    $tokens = $line.Trim().Split(' ', [System.StringSplitOptions]::RemoveEmptyEntries)
    if ($tokens.Length -gt 0) {
        return $tokens[0].Substring(0, [Math]::Min(40, $tokens[0].Length))
    }
    return 'unknown'
}

function Parse-Timestamp([string]$line) {
    $patterns = @(
        @{ regex = '\b\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\b'; fmt = 'yyyy-MM-dd HH:mm:ss' },
        @{ regex = '\b\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\b'; fmt = 'yyyy-MM-ddTHH:mm:ss' },
        @{ regex = '\b\d{4}-\d{2}-\d{2}\b'; fmt = 'yyyy-MM-dd' }
    )

    foreach ($p in $patterns) {
        if ($line -match $p.regex) {
            try {
                return [datetime]::ParseExact($matches[0], $p.fmt, [System.Globalization.CultureInfo]::InvariantCulture)
            }
            catch {
                continue
            }
        }
    }
    return $null
}

function Parse-DateInput([string]$value) {
    $formats = @('yyyy-MM-dd HH:mm:ss', 'yyyy-MM-ddTHH:mm:ss', 'yyyy-MM-dd')
    foreach ($f in $formats) {
        try {
            return [datetime]::ParseExact($value, $f, [System.Globalization.CultureInfo]::InvariantCulture)
        }
        catch {
            continue
        }
    }
    throw "Unsupported date format: $value"
}

function Load-AnomalyRules([string]$rulesFile, [string[]]$regexList) {
    $rules = @()

    if ($rulesFile) {
        if (-not (Test-Path $rulesFile)) {
            throw "Rules file not found: $rulesFile"
        }

        $raw = Get-Content -Path $rulesFile -Raw
        $parsed = $raw | ConvertFrom-Json
        foreach ($r in $parsed) {
            if (-not $r.name -or -not $r.pattern) { continue }
            $rules += [pscustomobject]@{
                name = [string]$r.name
                pattern = [string]$r.pattern
                severity = if ($r.severity) { [string]$r.severity } else { '' }
            }
        }
    }

    $idx = 1
    foreach ($rx in $regexList) {
        if (-not [string]::IsNullOrWhiteSpace($rx)) {
            $rules += [pscustomobject]@{
                name = "custom_rule_$idx"
                pattern = $rx
                severity = ''
            }
            $idx++
        }
    }

    return $rules
}

function Get-AnomalyMatches([string]$line, [object[]]$rules) {
    $matchesFound = @()
    foreach ($r in $rules) {
        if ($line -match $r.pattern) {
            $matchesFound += $r.name
        }
    }
    return $matchesFound
}

function New-EntryObject(
    [string]$file,
    [int]$lineNo,
    [string]$line,
    [object]$timestamp,
    [string]$severity,
    [string]$source,
    [object[]]$anomalies
) {
    [pscustomobject]@{
        file = $file
        line_no = $lineNo
        line = $line
        severity = $severity
        source = $source
        timestamp = $timestamp
        anomalies = $anomalies
        anomaly_count = $anomalies.Count
    }
}

function Test-EntryFilter(
    $entry,
    [string]$minSeverity,
    [string]$include,
    [string]$exclude,
    [object]$fromDt,
    [object]$toDt
) {
    if ($SeverityOrder[$entry.severity] -lt $SeverityOrder[$minSeverity]) { return $false }
    if ($include -and $entry.line.ToLower().Contains($include.ToLower()) -eq $false) { return $false }
    if ($exclude -and $entry.line.ToLower().Contains($exclude.ToLower())) { return $false }
    if ($fromDt -and ($null -eq $entry.timestamp -or $entry.timestamp -lt $fromDt)) { return $false }
    if ($toDt -and ($null -eq $entry.timestamp -or $entry.timestamp -gt $toDt)) { return $false }
    return $true
}

function Get-AllEntries([string[]]$files, [object[]]$rules) {
    $entries = @()
    foreach ($file in $files) {
        if (-not (Test-Path $file)) {
            throw "Missing file: $file"
        }

        $lineNo = 0
        Get-Content -Path $file | ForEach-Object {
            $lineNo++
            $line = [string]$_
            $entries += New-EntryObject -file $file -lineNo $lineNo -line $line -timestamp (Parse-Timestamp $line) -severity (Get-Severity $line) -source (Get-Source $line) -anomalies (Get-AnomalyMatches $line $rules)
        }
    }
    return $entries
}

function Build-Summary($entries, [string[]]$inputFiles, [int]$top) {
    $severityCounts = @{}
    foreach ($s in @('fatal', 'error', 'warn', 'info', 'debug', 'trace')) {
        $severityCounts[$s] = ($entries | Where-Object { $_.severity -eq $s } | Measure-Object).Count
    }

    $topSources = $entries | Group-Object source | Sort-Object Count -Descending | Select-Object -First $top | ForEach-Object {
        [pscustomobject]@{ source = $_.Name; count = $_.Count }
    }

    $topMessages = $entries | ForEach-Object {
        $msg = if ($_.line.Length -gt 120) { $_.line.Substring(0, 120) } else { $_.line }
        [pscustomobject]@{ msg = $msg }
    } | Group-Object msg | Sort-Object Count -Descending | Select-Object -First $top | ForEach-Object {
        [pscustomobject]@{ message = $_.Name; count = $_.Count }
    }

    $topAnomalies = $entries |
        ForEach-Object { $_.anomalies } |
        Where-Object { $_ } |
        Group-Object |
        Sort-Object Count -Descending |
        Select-Object -First $top |
        ForEach-Object { [pscustomobject]@{ anomaly = $_.Name; count = $_.Count } }

    return [pscustomobject]@{
        files = $inputFiles
        total_entries = $entries.Count
        severity_counts = $severityCounts
        top_sources = $topSources
        top_messages = $topMessages
        top_anomalies = $topAnomalies
        sample_issues = ($entries | Select-Object -First 20)
    }
}

function Export-EntriesCsv($entries, [string]$path) {
    $rows = $entries | ForEach-Object {
        [pscustomobject]@{
            file = $_.file
            line_no = $_.line_no
            severity = $_.severity
            source = $_.source
            timestamp = if ($_.timestamp) { $_.timestamp.ToString('s') } else { '' }
            anomaly_count = $_.anomaly_count
            anomalies = ($_.anomalies -join ';')
            line = $_.line
        }
    }
    $rows | Export-Csv -Path $path -NoTypeInformation -Encoding UTF8
}

function Export-SummaryHtml($summary, [string]$path) {
    $sevRows = @('fatal', 'error', 'warn', 'info', 'debug', 'trace') | ForEach-Object {
        "<tr><td>$_</td><td>$($summary.severity_counts[$_])</td></tr>"
    }

    $srcRows = $summary.top_sources | ForEach-Object {
        "<tr><td>$($_.source)</td><td>$($_.count)</td></tr>"
    }

    $anomRows = $summary.top_anomalies | ForEach-Object {
        "<tr><td>$($_.anomaly)</td><td>$($_.count)</td></tr>"
    }

    $msgRows = $summary.top_messages | ForEach-Object {
        "<tr><td>$($_.count)</td><td>$($_.message -replace '<','&lt;' -replace '>','&gt;')</td></tr>"
    }

    $sampleRows = $summary.sample_issues | ForEach-Object {
        $safeLine = ($_.line -replace '<','&lt;' -replace '>','&gt;')
        $safeAnom = ($_.anomalies -join ', ')
        "<tr><td>$($_.severity)</td><td>$($_.file)</td><td>$($_.line_no)</td><td>$safeAnom</td><td>$safeLine</td></tr>"
    }

    $html = @"
<!doctype html>
<html>
<head>
<meta charset="utf-8" />
<title>Log Analyzer Report</title>
<style>
body { font-family: Segoe UI, Arial, sans-serif; margin: 20px; }
h1, h2 { margin-bottom: 8px; }
table { border-collapse: collapse; width: 100%; margin-bottom: 18px; }
th, td { border: 1px solid #ddd; padding: 8px; text-align: left; }
th { background: #f4f4f4; }
.small { color: #666; font-size: 12px; }
</style>
</head>
<body>
<h1>Log Analyzer Report</h1>
<p class="small">Generated: $(Get-Date -Format s)</p>
<p>Files: $($summary.files -join ', ')</p>
<p>Total matching entries: $($summary.total_entries)</p>

<h2>Severity Counts</h2>
<table><tr><th>Severity</th><th>Count</th></tr>
$($sevRows -join "`n")
</table>

<h2>Top Sources</h2>
<table><tr><th>Source</th><th>Count</th></tr>
$($srcRows -join "`n")
</table>

<h2>Top Anomalies</h2>
<table><tr><th>Anomaly</th><th>Count</th></tr>
$($anomRows -join "`n")
</table>

<h2>Top Messages</h2>
<table><tr><th>Count</th><th>Message</th></tr>
$($msgRows -join "`n")
</table>

<h2>Sample Issues</h2>
<table><tr><th>Severity</th><th>File</th><th>Line</th><th>Anomalies</th><th>Message</th></tr>
$($sampleRows -join "`n")
</table>
</body>
</html>
"@

    Set-Content -Path $path -Value $html -Encoding UTF8
}

function Print-Summary($summary) {
    Write-Host "=== Log Analyzer Summary ==="
    Write-Host "Files: $($summary.files -join ', ')"
    Write-Host "Total matching entries: $($summary.total_entries)"
    Write-Host ""
    Write-Host "Severity counts:"
    foreach ($s in @('fatal', 'error', 'warn', 'info', 'debug', 'trace')) {
        Write-Host ("  {0,-5} {1}" -f $s, $summary.severity_counts[$s])
    }

    Write-Host ""
    Write-Host "Top sources:"
    foreach ($src in $summary.top_sources) {
        Write-Host ("  {0,-40} {1}" -f $src.source, $src.count)
    }

    Write-Host ""
    Write-Host "Top anomalies:"
    if ($summary.top_anomalies.Count -eq 0) {
        Write-Host "  (none)"
    } else {
        foreach ($a in $summary.top_anomalies) {
            Write-Host ("  {0,-40} {1}" -f $a.anomaly, $a.count)
        }
    }

    Write-Host ""
    Write-Host "Top messages:"
    foreach ($m in $summary.top_messages) {
        Write-Host ("  ({0}) {1}" -f $m.count, $m.message)
    }

    Write-Host ""
    Write-Host "Sample issues:"
    $summary.sample_issues | Select-Object -First 10 | ForEach-Object {
        $anom = if ($_.anomalies.Count -gt 0) { " anomalies=$($_.anomalies -join ',')" } else { '' }
        Write-Host ("  [{0}] {1}:{2} :: {3}{4}" -f $_.severity.ToUpper(), $_.file, $_.line_no, $_.line, $anom)
    }
}

$fromDt = $null
$toDt = $null
if ($From) { $fromDt = Parse-DateInput $From }
if ($To) { $toDt = Parse-DateInput $To }
$rules = Load-AnomalyRules -rulesFile $RulesFile -regexList $AnomalyRegex

if (-not $Watch) {
    $allEntries = Get-AllEntries -files $InputFiles -rules $rules
    $filtered = $allEntries | Where-Object { Test-EntryFilter -entry $_ -minSeverity $MinSeverity -include $Include -exclude $Exclude -fromDt $fromDt -toDt $toDt }
    $summary = Build-Summary -entries $filtered -inputFiles $InputFiles -top $Top

    if ($ExportCsv) { Export-EntriesCsv -entries $filtered -path $ExportCsv }
    if ($ExportHtml) { Export-SummaryHtml -summary $summary -path $ExportHtml }

    if ($Json) {
        $summary | ConvertTo-Json -Depth 8
        exit 0
    }

    Print-Summary -summary $summary
    exit 0
}

# Watch mode
$fileState = @{}
foreach ($file in $InputFiles) {
    if (-not (Test-Path $file)) {
        Write-Error "Missing file: $file"
        exit 2
    }
    $count = (Get-Content -Path $file | Measure-Object).Count
    $fileState[$file] = $count
}

Write-Host "[WATCH] Monitoring files for new log lines. Press Ctrl+C to stop."
$iterations = 0
$watchEntries = @()

while ($true) {
    foreach ($file in $InputFiles) {
        $currentCount = (Get-Content -Path $file | Measure-Object).Count
        $previousCount = $fileState[$file]

        if ($currentCount -gt $previousCount) {
            $newLines = Get-Content -Path $file | Select-Object -Skip $previousCount
            $lineNo = $previousCount
            foreach ($line in $newLines) {
                $lineNo++
                $entry = New-EntryObject -file $file -lineNo $lineNo -line ([string]$line) -timestamp (Parse-Timestamp $line) -severity (Get-Severity $line) -source (Get-Source $line) -anomalies (Get-AnomalyMatches $line $rules)
                if (Test-EntryFilter -entry $entry -minSeverity $MinSeverity -include $Include -exclude $Exclude -fromDt $fromDt -toDt $toDt) {
                    $watchEntries += $entry
                    $anom = if ($entry.anomalies.Count -gt 0) { " anomalies=$($entry.anomalies -join ',')" } else { '' }
                    Write-Host ("[{0}] {1}:{2} :: {3}{4}" -f $entry.severity.ToUpper(), $entry.file, $entry.line_no, $entry.line, $anom)
                }
            }
            $fileState[$file] = $currentCount
        }
    }

    $iterations++
    if ($MaxWatchIterations -gt 0 -and $iterations -ge $MaxWatchIterations) {
        break
    }

    Start-Sleep -Seconds $PollSeconds
}

$summary = Build-Summary -entries $watchEntries -inputFiles $InputFiles -top $Top
if ($ExportCsv) { Export-EntriesCsv -entries $watchEntries -path $ExportCsv }
if ($ExportHtml) { Export-SummaryHtml -summary $summary -path $ExportHtml }

if ($Json) {
    $summary | ConvertTo-Json -Depth 8
    exit 0
}

Write-Host ""
Write-Host "[WATCH] Final summary"
Print-Summary -summary $summary


