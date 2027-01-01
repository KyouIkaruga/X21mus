@echo off
rem X1側のアセンブル（PASMO）。PASMO の場所は環境変数 PASMO で変えられる
setlocal
cd /d %~dp0
if "%PASMO%"=="" set PASMO=pasmo.exe
rem X21PLAY.COM: 1行目に作った日時と大きさを出すので2回作る（1回目は同じ長さの仮の値。mkver.ps1）
powershell -NoProfile -ExecutionPolicy Bypass -File mkver.ps1 none VERSION.ASM
if errorlevel 1 goto fail
call :x21play
if errorlevel 1 goto fail
powershell -NoProfile -ExecutionPolicy Bypass -File mkver.ps1 X21PLAY.COM VERSION.ASM
if errorlevel 1 goto fail
call :x21play
if errorlevel 1 goto fail
echo X21PLAY.COM ができました
exit /b 0
rem X21PLAY.COM を作る（$8000 に置く本体を作り、起動部分とつなげる）
:x21play
"%PASMO%" --err X21PLAY.ASM X21PLAY.RAW X21PLAY.LST
if errorlevel 1 goto fail
rem 低い番地（$0200～）の部分と高い番地（$8000～）の部分を切り分けて、つなげる
powershell -NoProfile -ExecutionPolicy Bypass -File mkbin.ps1 X21PLAY.RAW X21PLAY.BIN
if errorlevel 1 goto fail
"%PASMO%" --err X21PLAY_L.ASM X21PLAY.COM
if errorlevel 1 goto fail
exit /b 0
:fail
echo アセンブルに失敗しました
exit /b 1
