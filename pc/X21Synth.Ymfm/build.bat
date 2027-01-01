@echo off
rem Build X21SynthYmfm.dll (x64). Needs Visual Studio C++ tools.
rem Output: bin\X21SynthYmfm.dll (X21Synth.csproj calls this).
setlocal
cd /d "%~dp0"

set "VSWHERE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
set "VSDIR="
for /f "usebackq delims=" %%i in (`"%VSWHERE%" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do set "VSDIR=%%i"
if not defined VSDIR (
  echo Visual Studio C++ tools not found
  exit /b 1
)
call "%VSDIR%\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1

if not exist bin mkdir bin
if not exist obj mkdir obj
cl /nologo /O2 /EHsc /std:c++17 /utf-8 /W3 /MT /LD /Foobj\ X21SynthYmfm.cpp ymfm\ymfm_opm.cpp ymfm\ymfm_ssg.cpp /Fe:bin\X21SynthYmfm.dll /link /NOLOGO || exit /b 1
exit /b 0
