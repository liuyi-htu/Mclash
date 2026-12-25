$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
$flutterProject = Join-Path $root "mclash"
$serviceProject = Join-Path $root "windows-service"
$packageDir = Join-Path $root "windows-package"
$mihomo = Join-Path $packageDir "mihomo.exe"
$defaultConfig = Join-Path $root "..\assets\default-config.yaml"
$releaseVersion = if ($env:MCLASH_VERSION) {
    $env:MCLASH_VERSION.Trim()
} else {
    "1.0.2"
}
if ($releaseVersion -notmatch '^\d+\.\d+\.\d+$') {
    throw "MCLASH_VERSION must use the x.y.z format without a v prefix."
}
$buildNumber = if ($env:MCLASH_BUILD_NUMBER) {
    $env:MCLASH_BUILD_NUMBER.Trim()
} else {
    "1"
}
if ($buildNumber -notmatch '^[1-9]\d*$') {
    throw "MCLASH_BUILD_NUMBER must be a positive integer."
}
$packageVersion = "$releaseVersion+$buildNumber"

# The package staging directory is intentionally not committed. Create it for
# clean checkouts before downloading cores and runtime data into it.
New-Item -ItemType Directory -Path $packageDir -Force | Out-Null

$isccCandidates = @(
    (Get-Command ISCC.exe -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source -First 1),
    (Join-Path ${env:ProgramFiles(x86)} "Inno Setup 6\ISCC.exe"),
    (Join-Path $env:ProgramFiles "Inno Setup 6\ISCC.exe"),
    "D:\Program Files\Inno Setup 6\ISCC.exe"
)
$iscc = $isccCandidates | Where-Object {
    $_ -and (Test-Path -LiteralPath $_ -PathType Leaf)
} | Select-Object -First 1
if (-not $iscc) {
    throw "Inno Setup 6 (ISCC.exe) was not found."
}

$releaseHeaders = @{
    Accept = "application/vnd.github+json"
    "X-GitHub-Api-Version" = "2022-11-28"
    "User-Agent" = "Mclash-Windows-Build"
}
if ($env:GH_TOKEN) {
    $releaseHeaders.Authorization = "Bearer $($env:GH_TOKEN)"
}

function Invoke-DownloadWithRetry {
    param(
        [Parameter(Mandatory = $true)][string]$Uri,
        [Parameter(Mandatory = $true)][string]$OutFile,
        [hashtable]$Headers = @{ "User-Agent" = "Mclash-Windows-Build" },
        [int]$MaxAttempts = 4
    )
    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        try {
            Invoke-WebRequest `
                -Headers $Headers `
                -Uri $Uri `
                -OutFile $OutFile
            return
        }
        catch {
            if ($attempt -ge $MaxAttempts) {
                throw
            }
            $delay = [int](2 * [math]::Pow(2, $attempt - 1))
            Write-Warning "Download failed (attempt $attempt/$MaxAttempts) for ${Uri}: $($_.Exception.Message). Retrying in ${delay}s..."
            Start-Sleep -Seconds $delay
        }
    }
}

$mihomoReleasePath = if ($env:MIHOMO_VERSION) {
    "tags/$([uri]::EscapeDataString($env:MIHOMO_VERSION))"
} else { "latest" }
$mihomoRelease = Invoke-RestMethod `
    -Headers $releaseHeaders `
    -Uri "https://api.github.com/repos/MetaCubeX/mihomo/releases/$mihomoReleasePath"
$expectedCoreVersion = $mihomoRelease.tag_name.TrimStart('v')
$cachedCoreMatches = $false
if (Test-Path -LiteralPath $mihomo -PathType Leaf) {
    try {
        $coreOutput = & $mihomo -v 2>&1
        $cachedCoreMatches = $LASTEXITCODE -eq 0 -and
            "$coreOutput" -match '(?i)\bv?(\d+\.\d+\.\d+)\b' -and
            $Matches[1] -eq $expectedCoreVersion
    } catch { $cachedCoreMatches = $false }
}
if (-not $cachedCoreMatches) {
    Write-Host "Downloading official mihomo Windows amd64 core ($mihomoReleasePath)..."
    $mihomoAsset = $mihomoRelease.assets | Where-Object {
        $_.name -eq "mihomo-windows-amd64-compatible-$($mihomoRelease.tag_name).zip"
    } | Select-Object -First 1
    if (-not $mihomoAsset -or -not $mihomoAsset.digest -or
        -not $mihomoAsset.digest.StartsWith("sha256:")) {
        throw "The latest mihomo release has no verifiable Windows amd64-compatible archive."
    }

    $archive = Join-Path $env:TEMP $mihomoAsset.name
    $extractDir = Join-Path $env:TEMP "mclash-mihomo-$([guid]::NewGuid())"
    try {
        Invoke-DownloadWithRetry `
            -Uri $mihomoAsset.browser_download_url `
            -OutFile $archive
        $expectedHash = $mihomoAsset.digest.Substring(7).ToUpperInvariant()
        $actualHash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash
        if ($actualHash -ne $expectedHash) {
            throw "mihomo SHA-256 mismatch: expected=$expectedHash actual=$actualHash"
        }
        Expand-Archive -LiteralPath $archive -DestinationPath $extractDir -Force
        $downloadedCore = Get-ChildItem -LiteralPath $extractDir -Filter "mihomo*.exe" -Recurse |
            Select-Object -First 1
        if (-not $downloadedCore) {
            throw "The mihomo archive does not contain an executable."
        }
        $candidateVersion = & $downloadedCore.FullName -v 2>&1
        if ($LASTEXITCODE -ne 0 -or
            "$candidateVersion" -notmatch '(?i)\bv?(\d+\.\d+\.\d+)\b' -or
            $Matches[1] -ne $expectedCoreVersion) {
            throw "Downloaded mihomo does not match expected version $expectedCoreVersion."
        }
        Copy-Item -LiteralPath $downloadedCore.FullName -Destination $mihomo -Force
    }
    finally {
        Remove-Item -LiteralPath $archive -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $extractDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host "Downloading default MetaCubeX MRS rulesets..."
$rulesetDir = Join-Path $packageDir "ruleset"
New-Item -ItemType Directory -Path $rulesetDir -Force | Out-Null
$mrsBaseUrl = if ($env:MCLASH_MRS_BASE_URL) { $env:MCLASH_MRS_BASE_URL.TrimEnd('/') } else { "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo" }
$defaultRulesets = @(
    @{ Local = "geosite-ai.mrs"; Remote = "geosite/category-ai-!cn.mrs" },
    @{ Local = "geosite-youtube.mrs"; Remote = "geosite/youtube.mrs" },
    @{ Local = "geosite-telegram.mrs"; Remote = "geosite/telegram.mrs" },
    @{ Local = "geoip-telegram.mrs"; Remote = "geoip/telegram.mrs" },
    @{ Local = "geosite-google.mrs"; Remote = "geosite/google.mrs" },
    @{ Local = "geosite-cn.mrs"; Remote = "geosite/cn.mrs" },
    @{ Local = "geosite-non-cn.mrs"; Remote = "geosite/geolocation-!cn.mrs" },
    @{ Local = "geoip-cn.mrs"; Remote = "geoip/cn.mrs" }
)

foreach ($entry in $defaultRulesets) {
    $destination = Join-Path $rulesetDir $entry.Local
    $temporary = "$destination.download"
    try {
        Invoke-DownloadWithRetry `
            -Uri "$mrsBaseUrl/$($entry.Remote)" `
            -OutFile $temporary
        if (-not (Test-Path -LiteralPath $temporary -PathType Leaf) -or
            (Get-Item -LiteralPath $temporary).Length -lt 4) {
            throw "Downloaded ruleset is empty: $($entry.Local)"
        }
        $header = [System.IO.File]::ReadAllBytes($temporary)[0..3]
        if ($header[0] -ne 0x28 -or $header[1] -ne 0xB5 -or $header[2] -ne 0x2F -or $header[3] -ne 0xFD) {
            throw "Downloaded ruleset is not a valid MRS (zstd) file: $($entry.Local)"
        }
        Move-Item -LiteralPath $temporary -Destination $destination -Force
    }
    finally {
        if (Test-Path -LiteralPath $temporary) {
            Remove-Item -LiteralPath $temporary -Force
        }
    }
    Write-Host "Ruleset ready: $($entry.Local)"
}

# Bundle the shared template under a project-local Flutter asset path.
$flutterAssets = Join-Path $flutterProject "assets"
New-Item -ItemType Directory -Path $flutterAssets -Force | Out-Null
Copy-Item -LiteralPath $defaultConfig -Destination (Join-Path $flutterAssets "default-config.yaml") -Force

Push-Location $flutterProject
try {
    flutter pub get
    if ($LASTEXITCODE -ne 0) {
        throw "flutter pub get failed."
    }
    dart format --output=none --set-exit-if-changed lib test
    if ($LASTEXITCODE -ne 0) {
        throw "Dart formatting check failed."
    }
    flutter analyze
    if ($LASTEXITCODE -ne 0) {
        throw "Flutter analysis failed."
    }
    flutter test
    if ($LASTEXITCODE -ne 0) {
        throw "Flutter tests failed."
    }
    flutter build windows --release
    if ($LASTEXITCODE -ne 0) {
        throw "Flutter Windows build failed."
    }
}
finally {
    Pop-Location
}

Push-Location $serviceProject
try {
    $env:GOOS = "windows"
    $env:GOARCH = "amd64"
    $env:CGO_ENABLED = "0"
    $unformatted = @(gofmt -l .)
    if ($unformatted.Count -gt 0) {
        throw "Go files are not formatted: $($unformatted -join ', ')"
    }
    go mod tidy -diff
    if ($LASTEXITCODE -ne 0) {
        throw "go.mod or go.sum is not tidy."
    }
    go vet ./...
    if ($LASTEXITCODE -ne 0) {
        throw "Go vet failed."
    }
    go test ./...
    if ($LASTEXITCODE -ne 0) {
        throw "Go tests failed."
    }
    Remove-Item -LiteralPath (Join-Path $packageDir "mihomoService.exe") -Force -ErrorAction SilentlyContinue
    go build -trimpath -ldflags="-s -w" -o "$packageDir\MclashService.exe" .
    if ($LASTEXITCODE -ne 0) {
        throw "Go service build failed."
    }
}
finally {
    Pop-Location
}

$releaseDir = Join-Path $flutterProject "build\windows\x64\runner\Release"
Remove-Item -LiteralPath (Join-Path $releaseDir "MclashService.exe") -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $releaseDir "mihomoService.exe") -Force -ErrorAction SilentlyContinue
Copy-Item -LiteralPath (Join-Path $packageDir "MclashService.exe") -Destination $releaseDir -Force
Copy-Item -LiteralPath $mihomo -Destination $releaseDir -Force

if (-not (Test-Path -LiteralPath $defaultConfig -PathType Leaf) -or
    (Get-Item -LiteralPath $defaultConfig).Length -eq 0) {
    throw "The bundled default mihomo configuration is missing or empty."
}
$defaultConfigContent = Get-Content -LiteralPath $defaultConfig -Raw
if ($defaultConfigContent -notmatch '(?m)^\s*(proxies|proxy-providers|proxy-groups|rules|mixed-port|port|socks-port|redir-port|tproxy-port)\s*:') {
    throw "The bundled default configuration is not a mihomo/Clash YAML configuration."
}

& $iscc "/DMyAppVersion=$releaseVersion" "/DMyBuildNumber=$buildNumber" `
    (Join-Path $root "installer\Mclash.iss")
if ($LASTEXITCODE -ne 0) {
    throw "Inno Setup failed with exit code $LASTEXITCODE."
}
$installer = Join-Path $root "installer\Output\Mclash-Windows-Setup-$packageVersion-x64.exe"
Write-Host "Windows installer: $installer"
