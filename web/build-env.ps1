$envPath = Join-Path $PSScriptRoot '.env'
$outPath = Join-Path $PSScriptRoot 'env-config.js'
if (-not (Test-Path $envPath)) {
  Write-Error "Missing $envPath"
  exit 1
}
$vars = @{}
Get-Content -Path $envPath -Encoding UTF8 | ForEach-Object {
  $line = $_.Trim()
  if (-not $line -or $line.StartsWith('#')) { return }
  $parts = $line -split '=', 2
  if ($parts.Count -eq 2) {
    $k = $parts[0].Trim()
    $v = $parts[1].Trim().Trim('"').Trim("'")
    $vars[$k] = $v
  }
}
$json = $vars | ConvertTo-Json -Compress
Set-Content -Path $outPath -Value "window.__LEXILEARN_ENV__=$json;" -Encoding UTF8
Write-Output "Generated $outPath from $envPath"
