# Imports do Game.exe (superfície de shims do runtime)

> Gerado por `zig build imports -- <Game.exe>` (somente leitura da cópia do usuário).
> Esta é a lista EXATA de funções Win32 que o runtime precisa implementar (M2).

```
=== imports de /workspaces/Testea/Madagascar_Win_Files_EN/Game Files/Game/Game.exe ===
  d3d8.dll       Direct3DCreate8
  WINMM.dll      timeEndPeriod
  WINMM.dll      timeGetTime
  WINMM.dll      timeBeginPeriod
  WINMM.dll      timeGetDevCaps
  binkw32.dll    _BinkOpenDirectSound@4
  binkw32.dll    _BinkSetSoundSystem@8
  binkw32.dll    _BinkWait@4
  binkw32.dll    _BinkDoFrame@4
  binkw32.dll    _BinkCopyToBuffer@28
  binkw32.dll    _BinkClose@4
  binkw32.dll    _BinkOpen@8
  binkw32.dll    _BinkNextFrame@4
  KERNEL32.dll   FlushFileBuffers
  KERNEL32.dll   GetFileAttributesExA
  KERNEL32.dll   GetTickCount
  KERNEL32.dll   CreateMutexA
  KERNEL32.dll   GetDriveTypeA
  KERNEL32.dll   GetLogicalDrives
  KERNEL32.dll   GetCurrentDirectoryA
  KERNEL32.dll   OutputDebugStringA
  KERNEL32.dll   QueryPerformanceFrequency
  KERNEL32.dll   QueryPerformanceCounter
  KERNEL32.dll   InitializeCriticalSection
  KERNEL32.dll   DeleteCriticalSection
  KERNEL32.dll   LeaveCriticalSection
  KERNEL32.dll   EnterCriticalSection
  KERNEL32.dll   GetFileSize
  KERNEL32.dll   CreateEventA
  KERNEL32.dll   SetFilePointer
  KERNEL32.dll   GetFileAttributesA
  KERNEL32.dll   GetVersionExA
  KERNEL32.dll   CloseHandle
  KERNEL32.dll   WaitForSingleObject
  KERNEL32.dll   ReleaseSemaphore
  KERNEL32.dll   CreateSemaphoreA
  KERNEL32.dll   SetThreadPriority
  KERNEL32.dll   InterlockedExchange
  KERNEL32.dll   InterlockedDecrement
  KERNEL32.dll   InterlockedIncrement
  KERNEL32.dll   FreeLibrary
  KERNEL32.dll   GetProcAddress
  KERNEL32.dll   LoadLibraryA
  KERNEL32.dll   GetSystemDirectoryA
  KERNEL32.dll   SetLastError
  KERNEL32.dll   GetModuleHandleA
  KERNEL32.dll   ReleaseMutex
  KERNEL32.dll   CreateFileA
  KERNEL32.dll   ReadFile
  KERNEL32.dll   ReadFileEx
  KERNEL32.dll   WriteFile
  KERNEL32.dll   CancelIo
  KERNEL32.dll   GetOverlappedResult
  KERNEL32.dll   ResumeThread
  KERNEL32.dll   CreateThread
  KERNEL32.dll   WideCharToMultiByte
  KERNEL32.dll   MultiByteToWideChar
  KERNEL32.dll   MapViewOfFile
  KERNEL32.dll   CreateFileMappingA
  KERNEL32.dll   CreateFileW
  KERNEL32.dll   UnmapViewOfFile
  KERNEL32.dll   HeapFree
  KERNEL32.dll   GetDiskFreeSpaceExA
  KERNEL32.dll   CompareStringA
  KERNEL32.dll   IsProcessorFeaturePresent
  KERNEL32.dll   GetLocaleInfoA
  KERNEL32.dll   GetCurrentProcessId
  KERNEL32.dll   GetFileType
  KERNEL32.dll   SetHandleCount
  KERNEL32.dll   GetEnvironmentStringsW
  KERNEL32.dll   FreeEnvironmentStringsW
  KERNEL32.dll   GetEnvironmentStrings
  KERNEL32.dll   FreeEnvironmentStringsA
  KERNEL32.dll   UnhandledExceptionFilter
  KERNEL32.dll   GetModuleFileNameA
  KERNEL32.dll   GetStdHandle
  KERNEL32.dll   IsBadWritePtr
  KERNEL32.dll   VirtualAlloc
  KERNEL32.dll   VirtualFree
  KERNEL32.dll   HeapCreate
  KERNEL32.dll   HeapDestroy
  KERNEL32.dll   GetStringTypeA
  KERNEL32.dll   GetOEMCP
  KERNEL32.dll   GetACP
  KERNEL32.dll   HeapSize
  KERNEL32.dll   SetUnhandledExceptionFilter
  KERNEL32.dll   TlsGetValue
  KERNEL32.dll   TlsSetValue
  KERNEL32.dll   TlsFree
  KERNEL32.dll   GetCurrentThreadId
  KERNEL32.dll   TlsAlloc
  KERNEL32.dll   GetCPInfo
  KERNEL32.dll   LCMapStringW
  KERNEL32.dll   LCMapStringA
  KERNEL32.dll   GetCurrentProcess
  KERNEL32.dll   TerminateProcess
  KERNEL32.dll   ExitProcess
  KERNEL32.dll   ExitThread
  KERNEL32.dll   GetSystemTimeAsFileTime
  KERNEL32.dll   HeapReAlloc
  KERNEL32.dll   HeapAlloc
  KERNEL32.dll   DeleteFileA
  KERNEL32.dll   CreateDirectoryA
  KERNEL32.dll   GetLastError
  KERNEL32.dll   Sleep
  KERNEL32.dll   IsBadCodePtr
  KERNEL32.dll   SetStdHandle
  KERNEL32.dll   GetTimeZoneInformation
  KERNEL32.dll   SetEndOfFile
  KERNEL32.dll   CompareStringW
  KERNEL32.dll   SetEnvironmentVariableA
  KERNEL32.dll   IsBadReadPtr
  KERNEL32.dll   VirtualQuery
  KERNEL32.dll   GetSystemInfo
  KERNEL32.dll   VirtualProtect
  KERNEL32.dll   GetStringTypeW
  KERNEL32.dll   GetCommandLineA
  KERNEL32.dll   GetStartupInfoA
  KERNEL32.dll   RaiseException
  KERNEL32.dll   RtlUnwind
  USER32.dll     MapVirtualKeyA
  USER32.dll     DestroyWindow
  USER32.dll     PeekMessageA
  USER32.dll     DispatchMessageA
  USER32.dll     TranslateMessage
  USER32.dll     SystemParametersInfoA
  USER32.dll     LoadIconA
  USER32.dll     RegisterClassExA
  USER32.dll     AdjustWindowRect
  USER32.dll     GetSystemMetrics
  USER32.dll     IsIconic
  USER32.dll     GetWindowLongA
  USER32.dll     SetWindowLongA
  USER32.dll     GetMenu
  USER32.dll     AdjustWindowRectEx
  USER32.dll     GetWindowRect
  USER32.dll     EnumDisplaySettingsA
  USER32.dll     UpdateWindow
  USER32.dll     ShowCursor
  USER32.dll     ShowWindow
  USER32.dll     InvalidateRect
  USER32.dll     ValidateRect
  USER32.dll     DefWindowProcA
  USER32.dll     SendMessageA
  USER32.dll     CharUpperA
  USER32.dll     CreateWindowExA
  USER32.dll     SetWindowPos
  USER32.dll     PtInRect
  USER32.dll     GetCursorPos
  USER32.dll     MessageBoxA
  USER32.dll     SetCapture
  USER32.dll     PostQuitMessage
  USER32.dll     wsprintfW
  USER32.dll     GetClientRect
  USER32.dll     ClientToScreen
  USER32.dll     SetCursorPos
  USER32.dll     GetForegroundWindow
  USER32.dll     ChangeDisplaySettingsA
  ADVAPI32.dll   RegOpenKeyA
  ADVAPI32.dll   RegCreateKeyA
  ADVAPI32.dll   RegCloseKey
  ADVAPI32.dll   RegQueryValueExA
  ADVAPI32.dll   RegSetValueExA
  ole32.dll      CoTaskMemFree
  ole32.dll      CoUninitialize
  ole32.dll      CoCreateInstance
  ole32.dll      CoInitialize
  ole32.dll      CoTaskMemAlloc
  DSOUND.dll     #11

=== resumo por DLL ===
  WINMM.dll      4 funções
  binkw32.dll    8 funções
  KERNEL32.dll   107 funções
  USER32.dll     38 funções
  DSOUND.dll     1 funções
  d3d8.dll       1 funções
  ole32.dll      5 funções
  ADVAPI32.dll   5 funções
```
