# The headless suite on Windows: powershell -ExecutionPolicy Bypass -File tests\run_windows.ps1 [test names...]
# Same rules as run.sh: a test passes when nothing prints ERR or FAIL and the script reaches its end.
# Set ASEPRITE to Aseprite.exe if it is not in Steam's usual folder.
param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Names)
$here = $PSScriptRoot
$src = (Resolve-Path "$here\..\src").Path
$ase = $env:ASEPRITE
if (-not $ase) { $ase = "${env:ProgramFiles(x86)}\Steam\steamapps\common\Aseprite\Aseprite.exe" }
if (-not (Test-Path $ase)) { Write-Output "Aseprite.exe not found: $ase"; exit 2 }
if (-not $env:ASE_DATA) { $env:ASE_DATA = "$(Split-Path $ase)\data" }   # the font and theme the tests draw with
$jobs = if ($env:JOBS) { [int]$env:JOBS } else { 4 }
$limit = if ($env:LIMIT) { [int]$env:LIMIT } else { 180 }
$out = "$here\out\windows"; New-Item -ItemType Directory -Force $out | Out-Null
if (-not $Names) { $Names = Get-ChildItem "$here\*.lua" | Where-Object { $_.Name -notmatch '^(perf_|lib)' } | ForEach-Object { $_.BaseName } }
$utf8 = New-Object System.Text.UTF8Encoding $false
$queue = New-Object System.Collections.Queue; $Names | ForEach-Object { $queue.Enqueue($_) }
$running = @(); $pass = 0; $fail = 0
function Text($p) {
  try { $s = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite'); $r = New-Object IO.StreamReader $s; $t = $r.ReadToEnd(); $r.Close(); $t } catch { "" }
}
while ($queue.Count -or $running.Count) {
  while ($queue.Count -and $running.Count -lt $jobs) {
    $t = $queue.Dequeue()
    $ext = "$out\ext_$t"; if (Test-Path $ext) { Remove-Item -Recurse -Force $ext }
    New-Item -ItemType Directory $ext | Out-Null
    Copy-Item "$src\*.lua", "$src\package.json" $ext; [IO.File]::WriteAllText("$ext\build.txt", "A`n", $utf8)
    $w = "$out\_w_$t.lua"; $l = "$out\$t.log"; $e = "$out\$t.err.log"
    [IO.File]::WriteAllText($w, "print(pcall(dofile, app.params.test))`nprint(`"@@END`")`n", $utf8)
    $a = "-b --script-param out=`"$out`" --script-param src=`"$src`" --script-param dir=`"$ext`" $env:PARAMS --script-param test=`"$here\$t.lua`" --script `"$w`""
    $p = Start-Process -FilePath $ase -ArgumentList $a -RedirectStandardOutput $l -RedirectStandardError $e -PassThru -WindowStyle Hidden
    $running += [pscustomobject]@{ t = $t; p = $p; l = $l; e = $e; w = $w; ext = $ext; at = Get-Date }
  }
  Start-Sleep -Milliseconds 200
  $still = @()
  foreach ($r in $running) {
    $log = Text $r.l; $ended = $log -match '@@END'
    if (-not $ended -and -not $r.p.HasExited -and ((Get-Date) - $r.at).TotalSeconds -lt $limit) { $still += $r; continue }
    if (-not $r.p.HasExited) { $r.p.WaitForExit(1000) | Out-Null; if (-not $r.p.HasExited) { $r.p.Kill() } }
    $log = (Text $r.l) + (Text $r.e)
    if ($log -notmatch '@@END') { $log += "`nFAIL no end: it hung or crashed (exit code $($r.p.ExitCode))" }
    Remove-Item -Recurse -Force $r.ext, $r.w -ErrorAction SilentlyContinue
    if ($log -cmatch '(?m)^true' -and $log -cnotmatch '(?m)^ *(ERR|FAIL)') { $pass++; Write-Output "PASS $($r.t)" }
    else { $fail++; Write-Output "FAIL $($r.t)"; ($log.Trim() -split "`r?`n" | Select-Object -Last 8) | ForEach-Object { Write-Output "     $_" } }
  }
  $running = $still
}
Write-Output "windows: $pass passed, $fail failed"
exit [int]($fail -gt 0)
