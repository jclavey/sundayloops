# SundayLoops (Tauri) on Windows: check mode on each GPU.
#
# Runs the app's checks in WebView2 (the app is in app\, no install needed),
# once on each GPU, then zips the results to bring back to the Mac.
# The app's window opens and closes many times: leave it alone while it runs
# (the preview checks need it visible). About 20-30 minutes in all.
#
#   Right-click > Run with PowerShell, or in PowerShell:
#   powershell -ExecutionPolicy Bypass -File .\Run-Checks.ps1
#
# -Gpu high, low or both (default both); -Quick runs only the GPU check;
# -Renderer runs only the GPU check and the renderer checks (parity with the
# Mac's Metal frames and loops, over the corpus in scenes\, then the same
# against the Mac's own WebGPU frames in references\; about 10 minutes);
# -Checks runs only the GPU check and milestone S phase 2's checks (limits,
# brightness and flashing, loop and motion against the Mac's figures for each
# scene, then Randomise timed; about 10 minutes); -Export runs only the GPU
# check and phase 3's export checks (four projects at each quality level and
# at a sweep of QPs, each checked after export with PSNR and banding; about
# 40 minutes). Its movies stay in the results folder; only two per GPU are
# zipped, to check by eye on the Mac. -Interface runs only the GPU check, the
# scripted editor drags on each GPU and the files check (milestone S phase 4;
# about 5 minutes), before the interface is tried by hand (README-interface.txt).

param(
    [ValidateSet("both", "high", "low")] [string] $Gpu = "both",
    [switch] $Quick,
    [switch] $Renderer,
    [switch] $Checks,
    [switch] $Export,
    [switch] $Interface
)

$ErrorActionPreference = "Stop"
$here = $PSScriptRoot
$stamp = Get-Date -Format "yyyyMMdd-HHmm"
$out = Join-Path $here "results-$stamp"
New-Item -ItemType Directory -Force $out | Out-Null
$log = Join-Path $out "run-log.txt"

function Say($text) {
    $line = "$(Get-Date -Format 'HH:mm:ss')  $text"
    Write-Host $line
    Add-Content -Path $log -Value $line
}

# --- The app ------------------------------------------------------------------------

# A plain folder (no installer): app\ beside this script, with the example projects.
$app = Join-Path $here "app\SundayLoops.exe"
if (-not (Test-Path $app)) { throw "Can't find $app. Unzip the whole folder first." }
Unblock-File -Path $app -ErrorAction SilentlyContinue   # downloaded files are marked as from the internet
$appDir = Split-Path $app
Say "App: $app"

# --- About this PC ----------------------------------------------------------------

$webview = $null
foreach ($k in @("HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}",
                 "HKCU:\Software\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}")) {
    if (Test-Path $k) { $webview = (Get-ItemProperty $k).pv; break }
}
$os = Get-CimInstance Win32_OperatingSystem
$system = [ordered]@{
    windows = "$($os.Caption) $($os.Version)"
    webview2 = $webview
    gpus = @(Get-CimInstance Win32_VideoController | ForEach-Object { [ordered]@{ name = $_.Name; driver = $_.DriverVersion } })
    displays = @(Get-CimInstance Win32_VideoController | ForEach-Object { "$($_.CurrentHorizontalResolution)x$($_.CurrentVerticalResolution) $($_.CurrentRefreshRate) Hz" })
    # Settings > System > Display > Graphics, per app (2 = high performance, 1 = power saving).
    gpuPreferences = @(if (Test-Path "HKCU:\Software\Microsoft\DirectX\UserGpuPreferences") {
        $p = Get-ItemProperty "HKCU:\Software\Microsoft\DirectX\UserGpuPreferences"
        $p.PSObject.Properties | Where-Object { $_.Name -notlike "PS*" } | ForEach-Object { "$($_.Name) = $($_.Value)" }
    })
}
$system | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $out "system.json")
Say "Windows $($system.windows), WebView2 $webview"
foreach ($g in $system.gpus) { Say "GPU: $($g.name) ($($g.driver))" }

# --- Running the app -----------------------------------------------------------------

function Run-App([string] $label, [string] $results, [hashtable] $vars, [int] $minutes = 15) {
    New-Item -ItemType Directory -Force $results | Out-Null
    $names = @("SUNDAYLOOPS_RUN", "SUNDAYLOOPS_SCENES", "SUNDAYLOOPS_ARGS", "SUNDAYLOOPS_GPU", "SUNDAYLOOPS_RESULTS", "SUNDAYLOOPS_QUIT")
    foreach ($n in $names) { Remove-Item "Env:$n" -ErrorAction SilentlyContinue }
    $env:SUNDAYLOOPS_RESULTS = $results
    $env:SUNDAYLOOPS_QUIT = "1"
    foreach ($k in $vars.Keys) { Set-Item "Env:$k" $vars[$k] }
    Say "$label ..."
    $t = Get-Date
    $p = Start-Process $app -WorkingDirectory $appDir -PassThru -RedirectStandardError (Join-Path $results "$label-stderr.txt")
    $null = $p.Handle   # keeps the process handle, so ExitCode is known after it exits
    if (-not $p.WaitForExit($minutes * 60 * 1000)) {
        Say "$label didn't finish in $minutes minutes: stopping it"
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
    }
    Say ("$label finished in {0:N0} s (exit {1})" -f ((Get-Date) - $t).TotalSeconds, $p.ExitCode)
    foreach ($n in $names) { Remove-Item "Env:$n" -ErrorAction SilentlyContinue }
    # Let WebView2's own processes close before the next run (a new GPU choice needs a fresh one).
    for ($i = 0; $i -lt 20; $i++) {
        $left = Get-Process msedgewebview2 -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.StartTime -ge $t }
        if (-not $left) { break }
        Start-Sleep -Milliseconds 500
    }
}

function Url([string] $s) { [uri]::EscapeDataString($s) }

# Which GPU WebView2 uses with no flag (Windows' choice), and with each flag.
Run-App "gpu-default" (Join-Path $out "default") @{ SUNDAYLOOPS_RUN = "hash"; SUNDAYLOOPS_SCENES = "gradient-snow"; SUNDAYLOOPS_GPU = "system" } 5
# And as the app runs when opened by hand (the discrete GPU, unless asked otherwise).
Run-App "gpu-app" (Join-Path $out "app") @{ SUNDAYLOOPS_RUN = "hash"; SUNDAYLOOPS_SCENES = "gradient-snow" } 5
foreach ($g in @("high", "low")) {
    Run-App "gpu-$g" (Join-Path $out $g) @{ SUNDAYLOOPS_RUN = "hash"; SUNDAYLOOPS_SCENES = "gradient-snow"; SUNDAYLOOPS_GPU = $g } 5
}

$scenes = Join-Path $here "scenes"
if (-not $Quick -and -not $Export -and -not $Interface -and -not (Test-Path (Join-Path $scenes "scenes.json"))) { throw "Can't find $scenes\scenes.json. Unzip the whole folder first." }

# The reference corpus (the app's own frames on the Mac), if the kit has it.
$references = Join-Path $here "references"
$hasReferences = Test-Path (Join-Path $references "scenes.json")

if (-not $Quick) {
    $gpus = if ($Gpu -eq "both") { @("high", "low") } else { @($Gpu) }
    $projects = Join-Path $appDir "projects"
    foreach ($g in $gpus) {
        $dir = Join-Path $out $g
        if ($Export) {
            # The quality levels as the app exports them (a second pass if the size is out of line),
            # then fixed QPs for calibration; every export checked, with PSNR and banding at two frames.
            $list = (@("gradient-snow", "heavy", "sprites", "dark-gradient") | ForEach-Object { Url (Join-Path $projects "$_.json") }) -join ","
            $exports = Join-Path $dir "export"
            New-Item -ItemType Directory -Force $exports | Out-Null
            Run-App "$g-export-quality" (Join-Path $dir "quality") @{ SUNDAYLOOPS_RUN = "export"; SUNDAYLOOPS_GPU = $g
                SUNDAYLOOPS_ARGS = "out=$(Url $exports)&projects=$list&quality=standard,high,maximum&banding=0,100" } 30
            Run-App "$g-export-qp" (Join-Path $dir "qp") @{ SUNDAYLOOPS_RUN = "export"; SUNDAYLOOPS_GPU = $g
                SUNDAYLOOPS_ARGS = "out=$(Url $exports)&projects=$list&qps=10,13,16,19&banding=0,100&keep=0" } 30
            # Two movies per GPU come back, to check on the Mac; the rest stay here for ProPresenter.
            $sample = Join-Path $dir "export-sample"
            New-Item -ItemType Directory -Force $sample | Out-Null
            foreach ($m in @("dark-gradient-high.mp4", "heavy-high.mp4")) {
                if (Test-Path (Join-Path $exports $m)) { Copy-Item (Join-Path $exports $m) $sample }
            }
            continue
        }
        if ($Interface) {
            Run-App "$g-editor" $dir @{ SUNDAYLOOPS_RUN = "editor"; SUNDAYLOOPS_ARGS = "heights=540,1080"; SUNDAYLOOPS_GPU = $g }
            continue
        }
        if ($Checks) {
            Run-App "$g-checks" $dir @{ SUNDAYLOOPS_RUN = "checks,randomise"; SUNDAYLOOPS_ARGS = "scenes=$(Url $scenes)"; SUNDAYLOOPS_GPU = $g } 30
            if ($hasReferences) {
                Run-App "$g-checks-references" $dir @{ SUNDAYLOOPS_RUN = "checks"; SUNDAYLOOPS_ARGS = "scenes=$(Url $references)&corpus=references"; SUNDAYLOOPS_GPU = $g } 30
            }
            continue
        }
        # Step 1: the renderer against the Mac's Metal frames, every layer type, preset, blend mode
        # and grade (failing frames saved as pictures), then every scene's loop.
        Run-App "$g-renderer" $dir @{ SUNDAYLOOPS_RUN = "match,loops"; SUNDAYLOOPS_ARGS = "scenes=$(Url $scenes)&pictures=1"; SUNDAYLOOPS_GPU = $g } 30
        # And against the app's own frames on the Mac (the reference corpus, which has the newer layer types too).
        if ($hasReferences) {
            Run-App "$g-references" $dir @{ SUNDAYLOOPS_RUN = "match,loops"; SUNDAYLOOPS_ARGS = "scenes=$(Url $references)&corpus=references&pictures=1"; SUNDAYLOOPS_GPU = $g } 30
        }
        if ($Renderer) { continue }
        Run-App "$g-speed" $dir @{ SUNDAYLOOPS_RUN = "bench,readback,preview"; SUNDAYLOOPS_SCENES = "gradient-snow,heavy"; SUNDAYLOOPS_GPU = $g }
        # Step 3: scripted slider drags in the editor at 540p and 1080p.
        Run-App "$g-editor" $dir @{ SUNDAYLOOPS_RUN = "editor"; SUNDAYLOOPS_ARGS = "heights=540,1080"; SUNDAYLOOPS_GPU = $g }
        # Step 5: export three projects (at the project's quality: a QP if WebView2 offers constant quality), each checked after export.
        $exports = Join-Path $dir "export"
        New-Item -ItemType Directory -Force $exports | Out-Null
        $list = (@("gradient-snow", "heavy", "sprites") | ForEach-Object { Url (Join-Path $projects "$_.json") }) -join ","
        Run-App "$g-export" $dir @{ SUNDAYLOOPS_RUN = "export"; SUNDAYLOOPS_ARGS = "out=$(Url $exports)&projects=$list"; SUNDAYLOOPS_GPU = $g } 20
    }
}

if (-not $Quick -and -not $Renderer -and -not $Checks -and -not $Export) {
    # Step 4, once: open a package the Swift code wrote, import images, Save As.
    $files = Join-Path $out "filecheck"
    Copy-Item -Recurse (Join-Path $here "filecheck") $files
    Run-App "files" (Join-Path $out "files") @{ SUNDAYLOOPS_RUN = "files"; SUNDAYLOOPS_ARGS = "dir=$(Url $files)" } 5
}

# --- Results ---------------------------------------------------------------------

foreach ($f in Get-ChildItem $out -Recurse -Filter "*-match.json") {
    $r = Get-Content $f.FullName -Raw | ConvertFrom-Json
    Say ("{0}: {1} of {2} scenes match the Mac" -f $f.Directory.Name, ($r.scenes - $r.failed.Count), $r.scenes)
}
foreach ($f in Get-ChildItem $out -Recurse -Filter "*-loops.json") {
    $r = Get-Content $f.FullName -Raw | ConvertFrom-Json
    Say ("{0}: {1} of {2} scenes loop" -f $f.Directory.Name, ($r.scenes - $r.failed.Count), $r.scenes)
}
foreach ($f in Get-ChildItem $out -Recurse -Filter "*-match-references.json") {
    $r = Get-Content $f.FullName -Raw | ConvertFrom-Json
    Say ("{0}: {1} of {2} scenes match the Mac's own references" -f $f.Directory.Name, ($r.scenes - $r.failed.Count), $r.scenes)
}
foreach ($f in Get-ChildItem $out -Recurse -Filter "*-loops-references.json") {
    $r = Get-Content $f.FullName -Raw | ConvertFrom-Json
    Say ("{0}: {1} of {2} reference scenes loop" -f $f.Directory.Name, ($r.scenes - $r.failed.Count), $r.scenes)
}
foreach ($f in Get-ChildItem $out -Recurse -Filter "*-export.json") {
    $r = Get-Content $f.FullName -Raw | ConvertFrom-Json
    $all = @($r.PSObject.Properties | ForEach-Object { $_.Value })
    $ok = @($all | Where-Object { $_.check -and $_.check.passed }).Count
    Say ("{0}\{1}: {2} of {3} exports pass the checks" -f $f.Directory.Parent.Name, $f.Directory.Name, $ok, $all.Count)
}
$zip = "$out.zip"
if ($Export) {
    # Without the movies (hundreds of MB), apart from the samples.
    $stage = "$out-zip"
    robocopy $out $stage /E /XD export /NFL /NDL /NJH /NJS | Out-Null
    Compress-Archive -Path "$stage\*" -DestinationPath $zip -Force
    Remove-Item -Recurse -Force $stage
} else {
    Compress-Archive -Path "$out\*" -DestinationPath $zip -Force
}
Say "Done. Bring back: $zip"
Write-Host ""
if ($Export) { Write-Host "The movies are in $out\<gpu>\export: please play some in ProPresenter (README-export.txt)." }
elseif ($Interface) { Write-Host "Now try the interface by hand: README-interface.txt, please." }
elseif (-not $Renderer -and -not $Checks) { Write-Host "Now the checks by hand in README.txt, please." }
Read-Host "Press Enter to close"
