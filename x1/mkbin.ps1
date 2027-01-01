# mkbin.ps1 - X21PLAY.RAW (PASMO output, from $0200 to X_END with a zero-filled gap) -> X21PLAY.BIN
# X21PLAY.BIN = low part ($0200-) followed by high part ($8000-). The first 4 bytes of the low part
# are its own length and the high part's length (see the end of X21PLAY.ASM).
param([string]$raw, [string]$bin)
$b = [IO.File]::ReadAllBytes($raw)
$lo = $b[0] + 256 * $b[1]
$hi = $b[2] + 256 * $b[3]
$ofs = 0x8000 - 0x200
if ($lo -lt 4 -or $lo -gt $ofs -or $b.Length -ne $ofs + $hi) {
    Write-Output "mkbin: bad layout (low=$lo high=$hi raw=$($b.Length))"
    exit 1
}
$o = New-Object byte[] ($lo + $hi)
[Array]::Copy($b, 0, $o, 0, $lo)
[Array]::Copy($b, $ofs, $o, $lo, $hi)
[IO.File]::WriteAllBytes($bin, $o)
exit 0
