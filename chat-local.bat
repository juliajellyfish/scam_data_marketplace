@echo off
REM Run the AI chat (Edge Function company-chat) on this computer at http://localhost:8000
REM Needs ..\chat-local.env (outside the web folder so the key is never uploaded)
REM with SUPABASE_URL, SUPABASE_ANON_KEY and MARKETPLACE_GEMINI_API_KEY
REM (Keep this file ASCII only: Thai text breaks cmd.exe)
cd /d "%~dp0"
if not exist "..\chat-local.env" (
  echo [ERROR] File ..\chat-local.env not found
  pause
  exit /b 1
)
echo Starting local AI chat on http://localhost:8000 ...
echo Keep this window open while testing. Press Ctrl+C to stop.
npx -y deno@2 run --allow-net --allow-env --allow-read --env-file="..\chat-local.env" supabase\functions\company-chat\index.ts
echo.
echo [STOPPED] If you see "AddrInUse", another copy is already running on port 8000.
pause
