param(
	[string]$Suite = "",
	[int]$TimeoutSec = 300,
	[switch]$Verbose
)
# Runs the headless test suite with a hard timeout so a hung run can never leave a Godot process behind.
#   powershell -ExecutionPolicy Bypass -File tools\test.ps1 -Suite core
#   powershell -ExecutionPolicy Bypass -File tools\test.ps1            (all suites)
# Exit code: 0 = all passed, 1 = failures, 2 = timeout, 127 = Godot not found.
$ErrorActionPreference = "Continue"
$root = Split-Path -Parent $PSScriptRoot

$godot = $env:GODOT_BIN
if (-not $godot -or -not (Test-Path $godot)) {
	$godot = Join-Path $env:LOCALAPPDATA "Temp\opencode\godot\Godot_v4.8-stable_win64_console.exe"
}
if (-not (Test-Path $godot)) {
	$cmd = Get-Command godot -ErrorAction SilentlyContinue
	if ($cmd) { $godot = $cmd.Source }
}
if (-not $godot -or -not (Test-Path $godot)) {
	Write-Output "Godot 4.8 not found. Set GODOT_BIN to the Godot executable."
	exit 127
}

$argList = @("--headless", "--path", $root, "--fixed-fps", "60", "--quit-after", "4000000", "res://tests/run.tscn", "--")
if ($Suite) { $argList += "--suite=$Suite" }
if ($Verbose) { $argList += "--verbose" }

$log = Join-Path $env:TEMP ("quietloom_test_" + $PID + ".log")
$err = "$log.err"
$p = Start-Process -FilePath $godot -ArgumentList $argList -RedirectStandardOutput $log -RedirectStandardError $err -NoNewWindow -PassThru
$code = 2
if ($p.WaitForExit($TimeoutSec * 1000)) {
	$code = $p.ExitCode
} else {
	Write-Output "TIMEOUT after $TimeoutSec s - killing Godot"
	try { $p.Kill() } catch {}
	Start-Sleep -Milliseconds 500
}
if (Test-Path $log) { Get-Content $log }
if (Test-Path $err) { Get-Content $err }
Remove-Item $log, $err -ErrorAction SilentlyContinue
exit $code
