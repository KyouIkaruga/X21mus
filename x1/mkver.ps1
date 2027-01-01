# mkver.ps1 - write VERSION.ASM: "X21 PLAYER" and the size of X21PLAY.COM shown on row 1 of the X1 screen.
# build.bat assembles X21PLAY twice: first with a placeholder of the same length, then with the real size.
# Usage: mkver.ps1 <X21PLAY.COM, or "none" for the placeholder> <VERSION.ASM>
param([string]$com, [string]$out)
if ($com -eq "none") {
    $s = "X21 PLAYER     0 byte"
} else {
    # X21PLAY.COM is always under 64KB, so the size fits in 5 digits and both passes have the same length
    $size = (Get-Item $com).Length
    $s = "X21 PLAYER " + $size.ToString().PadLeft(5) + " byte"
}
$text = "; VERSION.ASM - made by build.bat (mkver.ps1). Do not edit.`r`n" +
        "; Row 1 of the X1 screen: X21 PLAYER and the size of X21PLAY.COM`r`n" +
        "X_MSG_TITLE:    DB '" + $s + "$'`r`n"
[IO.File]::WriteAllText($out, $text, [Text.Encoding]::ASCII)
exit 0
