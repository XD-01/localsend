@echo off
setlocal
set APP_HOME=%~dp0
if defined NODE_HOME (
  set NODE_EXE=%NODE_HOME%\node.exe
) else (
  set NODE_EXE=node
)
if not exist "%APP_HOME%node_modules\@ohos\hvigor\bin\hvigor.js" (
  echo Hvigor dependencies are missing. Run: npm install --registry=https://repo.harmonyos.com/npm/
  exit /b 1
)
set NODE_PATH=%APP_HOME%node_modules;%NODE_PATH%
"%NODE_EXE%" "%APP_HOME%node_modules\@ohos\hvigor\bin\hvigor.js" %*
