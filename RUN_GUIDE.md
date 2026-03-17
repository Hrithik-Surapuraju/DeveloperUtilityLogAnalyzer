# Run Guide - Developer Utility Tool Log Analyzer

This guide is designed for first-time users and includes copy/paste commands with sample files.

Project folder:
`C:\DeveloperUtilityLogAnalyzer`

---

## Quick Start (2 minutes)

1. Open PowerShell.
2. Run:

```powershell
cd C:\DeveloperUtilityLogAnalyzer
powershell -ExecutionPolicy Bypass -File .\log_analyzer.ps1 -InputFiles .\sample.log
```

You will see:
- severity counts
- top sources
- top messages
- sample issues

---

## Use Sample Logs Included in Project

Files included:
- `sample.log`
- `watch_sample.log`
- `rules.sample.json`
- `samples\complex_gateway.log`
- `samples\complex_payments.log`
- `samples\complex_worker.log`
- `samples\complex_orders.log`
- `samples\complex_auth_json.log`
- `samples\very_large_mixed.log` (12,000-line stress sample)

### Analyze warnings and errors only

```powershell
powershell -ExecutionPolicy Bypass -File .\log_analyzer.ps1 -InputFiles .\sample.log -MinSeverity warn
```

### Detect anomalies using sample regex rules

```powershell
powershell -ExecutionPolicy Bypass -File .\log_analyzer.ps1 `
  -InputFiles .\sample.log `
  -RulesFile .\rules.sample.json
```

### Export CSV and HTML reports

```powershell
powershell -ExecutionPolicy Bypass -File .\log_analyzer.ps1 `
  -InputFiles .\sample.log `
  -RulesFile .\rules.sample.json `
  -ExportCsv .\report.csv `
  -ExportHtml .\report.html
```

Open report:

```powershell
start .\report.html
```

### Stress test with very large mixed log

```powershell
powershell -ExecutionPolicy Bypass -File .\log_analyzer.ps1 `
  -InputFiles .\samples\very_large_mixed.log `
  -MinSeverity warn `
  -RulesFile .\rules.sample.json `
  -ExportCsv .\samples\very_large_report.csv `
  -ExportHtml .\samples\very_large_report.html
```

Open the stress report:

```powershell
start .\samples\very_large_report.html
```

---

## Live Monitoring (Watch Mode)

Watch log file updates in near real time:

```powershell
powershell -ExecutionPolicy Bypass -File .\log_analyzer.ps1 `
  -InputFiles .\watch_sample.log `
  -Watch -PollSeconds 2
```

Stop with `Ctrl + C`.

For short demo runs:

```powershell
powershell -ExecutionPolicy Bypass -File .\log_analyzer.ps1 `
  -InputFiles .\watch_sample.log `
  -Watch -PollSeconds 1 -MaxWatchIterations 5
```

---

## Useful Filters

### Include text

```powershell
powershell -ExecutionPolicy Bypass -File .\log_analyzer.ps1 -InputFiles .\sample.log -Include timeout
```

### Exclude text

```powershell
powershell -ExecutionPolicy Bypass -File .\log_analyzer.ps1 -InputFiles .\sample.log -Exclude debug
```

### Date range

```powershell
powershell -ExecutionPolicy Bypass -File .\log_analyzer.ps1 `
  -InputFiles .\sample.log `
  -From "2025-09-08 10:00:00" `
  -To "2025-09-08 10:00:07"
```

Supported date formats:
- `YYYY-MM-DD`
- `YYYY-MM-DD HH:MM:SS`
- `YYYY-MM-DDTHH:MM:SS`

### JSON output

```powershell
powershell -ExecutionPolicy Bypass -File .\log_analyzer.ps1 -InputFiles .\sample.log -Json
```

---

## Analyze Your Own Logs

Single log file:

```powershell
powershell -ExecutionPolicy Bypass -File .\log_analyzer.ps1 -InputFiles C:\logs\app.log
```

Multiple logs:

```powershell
powershell -ExecutionPolicy Bypass -File .\log_analyzer.ps1 `
  -InputFiles C:\logs\app.log,C:\logs\server.log,C:\logs\worker.log `
  -MinSeverity error
```

---

## Troubleshooting

### Script policy warning
Use this command format:

```powershell
powershell -ExecutionPolicy Bypass -File .\log_analyzer.ps1 -InputFiles .\sample.log
```

### File not found
- Confirm file path exists
- Use full path if needed

### No matching output
- Lower severity (`-MinSeverity trace`)
- Remove strict `-Include`
- Expand date range

---

## Optional Python Command

If Python is installed:

```powershell
python .\log_analyzer.py -i .\sample.log --min-severity warn
```

PowerShell script remains the recommended default.



