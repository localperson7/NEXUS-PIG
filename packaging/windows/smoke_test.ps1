# NEXUS PIG Windows launch smoke test (runs on a real Windows runner).
#
# Launches nexus_pig.exe from the given directory, then requires that:
#   1. the process is still alive after the startup window,
#   2. it owns a visible top-level window,
#   3. the SQLite database was created with the expected user_version
#      (GoalsDatabase.open() runs only after RustLib.init() succeeds, so this
#      also proves the Rust DLL loaded through FFI).
# A screenshot of the primary screen is written to -ScreenshotPath.
#
# Usage: pwsh packaging/windows/smoke_test.ps1 -AppDir <dir> -Label <name> -ScreenshotPath <png>
param(
  [Parameter(Mandatory = $true)][string]$AppDir,
  [Parameter(Mandatory = $true)][string]$Label,
  [Parameter(Mandatory = $true)][string]$ScreenshotPath,
  [int]$StartupSeconds = 25,
  [int]$ExpectedSchema = 7
)
$ErrorActionPreference = 'Stop'

$exe = Join-Path $AppDir 'nexus_pig.exe'
if (-not (Test-Path $exe)) { throw "[$Label] nexus_pig.exe not found in $AppDir" }

# Fresh, isolated data directory for this run. path_provider resolves the
# application support directory from the exe's CompanyName/ProductName.
$dataDir = Join-Path $env:APPDATA 'com.nexuspig\NEXUS PIG'
if (Test-Path $dataDir) { Remove-Item -Recurse -Force $dataDir }

Write-Host "[$Label] launching $exe"
$proc = Start-Process -FilePath $exe -WorkingDirectory $AppDir -PassThru
Start-Sleep -Seconds $StartupSeconds
$proc.Refresh()
if ($proc.HasExited) { throw "[$Label] process exited early with code $($proc.ExitCode)" }

Write-Host "[$Label] alive after ${StartupSeconds}s; pid=$($proc.Id) title='$($proc.MainWindowTitle)' handle=$($proc.MainWindowHandle)"
if ($proc.MainWindowHandle -eq 0) { throw "[$Label] no top-level window" }

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$bmp = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
$gfx = [System.Drawing.Graphics]::FromImage($bmp)
$gfx.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
New-Item -ItemType Directory -Force -Path (Split-Path $ScreenshotPath) | Out-Null
$bmp.Save($ScreenshotPath, [System.Drawing.Imaging.ImageFormat]::Png)
$gfx.Dispose(); $bmp.Dispose()
Write-Host "[$Label] screenshot: $ScreenshotPath"

$db = Join-Path $dataDir 'nexus_pig_goals.db'
if (-not (Test-Path $db)) { throw "[$Label] database not created at $db" }
$schema = (python -c "import sqlite3,sys; c=sqlite3.connect('file:'+sys.argv[1]+'?mode=ro', uri=True); print(c.execute('PRAGMA user_version').fetchone()[0])" $db).Trim()
Write-Host "[$Label] database $db user_version=$schema"
if ([int]$schema -ne $ExpectedSchema) { throw "[$Label] unexpected schema $schema (expected $ExpectedSchema)" }

Stop-Process -Id $proc.Id -Force
Start-Sleep -Seconds 2
Remove-Item -Recurse -Force $dataDir
Write-Host "[$Label] PASS"
