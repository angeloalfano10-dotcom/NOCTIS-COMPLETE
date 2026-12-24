$ErrorActionPreference = "Stop"
Set-Location -Path $PSScriptRoot

$secretsUrl = "https://github.com/angeloalfano10-dotcom/NOCTIS-COMPLETE/settings/secrets/actions"
$releasesUrl = "https://noctis-bridge.noctis-bridge.workers.dev/releases"

Write-Host ""
Write-Host "NOCTIS release key reset" -ForegroundColor Cyan
Write-Host "------------------------" -ForegroundColor DarkGray
Write-Host "Press Enter to generate a strong key (recommended), or type your own of at least 20 characters."
Write-Host ""

$inputKey = Read-Host "New key"
if ([string]::IsNullOrWhiteSpace($inputKey)) {
    $bytes = New-Object byte[] 24
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $newKey = [Convert]::ToBase64String($bytes).TrimEnd("=").Replace("+", "-").Replace("/", "_")
    Write-Host ""
    Write-Host "Generated a new key for you." -ForegroundColor Green
} else {
    $newKey = $inputKey.Trim()
    if ($newKey.Length -lt 20) {
        Write-Host "That key is too short: it guards software updates. Use at least 20 characters, or press Enter next time." -ForegroundColor Red
        exit 1
    }
}

Write-Host ""
Write-Host "Saving key to Cloudflare (RELEASE_TOKEN)..." -ForegroundColor Yellow

$newKey | npx.cmd wrangler secret put RELEASE_TOKEN
if ($LASTEXITCODE -ne 0) {
    Write-Host ""
    Write-Host "Could not update Cloudflare secret. Make sure you are signed in to wrangler." -ForegroundColor Red
    exit $LASTEXITCODE
}

Set-Clipboard -Value $newKey

Write-Host ""
Write-Host "Done! Your new key is copied to your clipboard." -ForegroundColor Green
Write-Host ""
Write-Host "Opening two pages for you:" -ForegroundColor Cyan
Write-Host "  1. GitHub Secrets -> update NOCTIS_RELEASE_TOKEN (press Ctrl+V)"
Write-Host "  2. NOCTIS Updates -> sign in with the same key (press Ctrl+V)"
Write-Host ""

Start-Process $secretsUrl
Start-Process $releasesUrl

Write-Host "If a page didn't open, visit:" -ForegroundColor DarkGray
Write-Host "  $secretsUrl"
Write-Host "  $releasesUrl"
Write-Host ""
