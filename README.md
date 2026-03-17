# Developer Utility Tool - Log Analyzer

CLI utility to analyze logs quickly.

## Core Features
- Parse one or more log files
- Severity detection (`fatal/error/warn/info/debug/trace`)
- Source detection (bracket tags/package-like names)
- Keyword include/exclude filters
- Time window filtering (`-From`, `-To`)

## New Features
- Regex anomaly detection rules
- CSV export of filtered entries
- HTML report export
- Live watch mode (tail-like) for new log lines

## Usage

### Basic
```powershell
powershell -ExecutionPolicy Bypass -File .\tools\log_analyzer\log_analyzer.ps1 -InputFiles .\tools\log_analyzer\sample.log
```

### Anomaly Rules
```powershell
powershell -ExecutionPolicy Bypass -File .\tools\log_analyzer\log_analyzer.ps1 `
  -InputFiles .\tools\log_analyzer\sample.log `
  -RulesFile .\tools\log_analyzer\rules.sample.json `
  -MinSeverity warn
```

### Export CSV + HTML
```powershell
powershell -ExecutionPolicy Bypass -File .\tools\log_analyzer\log_analyzer.ps1 `
  -InputFiles .\tools\log_analyzer\sample.log `
  -RulesFile .\tools\log_analyzer\rules.sample.json `
  -ExportCsv .\tools\log_analyzer\report.csv `
  -ExportHtml .\tools\log_analyzer\report.html
```

### Watch Mode
```powershell
powershell -ExecutionPolicy Bypass -File .\tools\log_analyzer\log_analyzer.ps1 `
  -InputFiles .\tools\log_analyzer\sample.log `
  -Watch -PollSeconds 2
```

Optional for controlled run:
```powershell
powershell -ExecutionPolicy Bypass -File .\tools\log_analyzer\log_analyzer.ps1 `
  -InputFiles .\tools\log_analyzer\sample.log `
  -Watch -PollSeconds 1 -MaxWatchIterations 3
```

## Date formats
- `YYYY-MM-DD`
- `YYYY-MM-DD HH:MM:SS`
- `YYYY-MM-DDTHH:MM:SS`
