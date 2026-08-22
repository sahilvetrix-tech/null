<# :
@echo off
:: Slayer High-Performance Patcher Loader - Silent Version
setlocal
cd /d "%~dp0"

:: Check for Admin rights and self-elevate silently
openfiles >nul 2>&1
if %errorlevel% neq 0 (
    %SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%0' -Verb RunAs -WindowStyle Hidden"
    exit /b
)

:: Run the PowerShell code hidden
%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command "iex ((Get-Content -Path '%~f0' -Raw))"
exit /b
#>

# --- SLAYER POWERSHELL CODE START ---
# Note: History logging is disabled via -NoProfile

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Collections.Generic;
using System.Threading.Tasks;
using System.Diagnostics;
using System.Linq;
using System.Collections.Concurrent;

public class SlayerScanner {
    [DllImport("kernel32.dll")] public static extern IntPtr OpenProcess(int dwDesiredAccess, bool bInheritHandle, int dwProcessId);
    [DllImport("kernel32.dll")] public static extern bool ReadProcessMemory(IntPtr hProcess, IntPtr lpBaseAddress, byte[] lpBuffer, int dwSize, out IntPtr lpNumberOfBytesRead);
    [DllImport("kernel32.dll")] public static extern bool WriteProcessMemory(IntPtr hProcess, IntPtr lpBaseAddress, byte[] lpBuffer, int dwSize, out IntPtr lpNumberOfBytesWritten);
    [DllImport("kernel32.dll")] public static extern int VirtualQueryEx(IntPtr hProcess, IntPtr lpAddress, out MEMORY_BASIC_INFORMATION lpBuffer, int dwLength);
    [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr hObject);
    [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vKey);

    [StructLayout(LayoutKind.Sequential)]
    public struct MEMORY_BASIC_INFORMATION {
        public IntPtr BaseAddress;
        public IntPtr AllocationBase;
        public uint AllocationProtect;
        public IntPtr RegionSize;
        public uint State;
        public uint Protect;
        public uint Type;
    }

    public const int PROCESS_ALL_ACCESS = 0x1F0FFF;
    public const uint MEM_COMMIT = 0x1000;
    public const uint MEM_MAPPED = 0x40000;
    public const uint PAGE_WRITECOMBINE = 0x400;
    private const long TARGET_REGION_SIZE = 0x200000; 
    private const int BUFFER_SIZE = 512 * 1024;      

    private static List<IntPtr> AddressesBySlayer = new List<IntPtr>();
    private static ConcurrentDictionary<long, byte[]> originalValuesbySlayer = new ConcurrentDictionary<long, byte[]>();
    private static readonly string Signature = "FF FF FF FF 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 FF FF FF FF 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 ?? ?? ?? ?? ?? ?? ?? ?? ?? ?? ?? ?? ?? ?? ?? ?? 00 00 00 00 ?? ?? ?? ?? 00 00 00 00 ?? ?? ?? ?? 00 00 00 00 00 00 00 00 00 00 00 00 00 00 A5 43";

    private static IntPtr GetHandle() {
        Process targetProc = Process.GetProcessesByName("HD-Player").FirstOrDefault() 
                          ?? Process.GetProcessesByName("nehal").FirstOrDefault();
        if (targetProc == null) return IntPtr.Zero;
        return OpenProcess(PROCESS_ALL_ACCESS, false, targetProc.Id);
    }

    public static void Scan() {
        IntPtr hProcess = GetHandle();
        if (hProcess == IntPtr.Zero) {
            return;
        }

        AddressesBySlayer.Clear();
        string[] parts = Signature.Split(' ');
        byte[] pattern = new byte[parts.Length];
        bool[] mask = new bool[parts.Length]; 
        for (int i = 0; i < parts.Length; i++) {
            if (parts[i] == "??") mask[i] = false;
            else { pattern[i] = Convert.ToByte(parts[i], 16); mask[i] = true; }
        }

        List<IntPtr> regions = new List<IntPtr>();
        IntPtr address = IntPtr.Zero;
        MEMORY_BASIC_INFORMATION mbi;
        while (VirtualQueryEx(hProcess, address, out mbi, Marshal.SizeOf(typeof(MEMORY_BASIC_INFORMATION))) != 0) {
            if (mbi.State == MEM_COMMIT && (long)mbi.RegionSize == TARGET_REGION_SIZE && (mbi.Type & MEM_MAPPED) == 0 && (mbi.Protect & PAGE_WRITECOMBINE) == 0)
                regions.Add(mbi.BaseAddress);
            address = new IntPtr(mbi.BaseAddress.ToInt64() + mbi.RegionSize.ToInt64());
        }
       
        Parallel.ForEach(regions, regionBase => {
            byte[] buffer = new byte[BUFFER_SIZE + pattern.Length];
            IntPtr bytesRead;
            for (long offset = 0; offset < TARGET_REGION_SIZE; offset += BUFFER_SIZE) {
                IntPtr currentAddr = new IntPtr(regionBase.ToInt64() + offset);
                if (ReadProcessMemory(hProcess, currentAddr, buffer, BUFFER_SIZE, out bytesRead)) {
                    for (int i = 0; i <= (int)bytesRead - pattern.Length; i++) {
                        bool found = true;
                        for (int j = 0; j < pattern.Length; j++) {
                            if (mask[j] && buffer[i + j] != pattern[j]) { found = false; break; }
                        }
                        if (found) {
                            lock(AddressesBySlayer) {
                                AddressesBySlayer.Add(new IntPtr(currentAddr.ToInt64() + i));
                            }
                        }
                    }
                }
            }
        });

        CloseHandle(hProcess);
    }

    public static void ApplyNeck() {
        Restore(); 
        if (AddressesBySlayer.Count == 0) {
            return;
        }

        IntPtr hProcess = GetHandle();
        if (hProcess == IntPtr.Zero) return;

        foreach (IntPtr addr in AddressesBySlayer) {
            IntPtr addrRead = new IntPtr(addr.ToInt64() + 0xB8);
            IntPtr addrWrite = new IntPtr(addr.ToInt64() + 0xB4);
            byte[] valRead = new byte[8];
            byte[] valWrite = new byte[8];
            IntPtr ignored;

            if (ReadProcessMemory(hProcess, addrRead, valRead, 8, out ignored) &&
                ReadProcessMemory(hProcess, addrWrite, valWrite, 8, out ignored)) {
                
                originalValuesbySlayer.TryAdd(addrRead.ToInt64(), valRead);
                originalValuesbySlayer.TryAdd(addrWrite.ToInt64(), valWrite);

                WriteProcessMemory(hProcess, addrRead, valWrite, 8, out ignored);
                WriteProcessMemory(hProcess, addrWrite, valRead, 8, out ignored);
            }
        }
        CloseHandle(hProcess);
    }

    public static void Restore() {
        if (originalValuesbySlayer.IsEmpty) return;
        IntPtr hProcess = GetHandle();
        if (hProcess == IntPtr.Zero) return;

        foreach (var entry in originalValuesbySlayer) {
            IntPtr targetAddr = new IntPtr(entry.Key);
            IntPtr ignored;
            WriteProcessMemory(hProcess, targetAddr, entry.Value, 8, out ignored);
        }
        originalValuesbySlayer.Clear();
        CloseHandle(hProcess);
    }
}
"@

# Main Loop - Silent with Exit Key (F4)
$running = $true
while ($running) {
    # F6: Scan + Apply
    if ([SlayerScanner]::GetAsyncKeyState(0x75) -band 0x8000) { 
        [SlayerScanner]::Scan()
        [SlayerScanner]::ApplyNeck()
        Start-Sleep -Milliseconds 500
    }
    # F3: Now also Scan + Apply (fresh)
    if ([SlayerScanner]::GetAsyncKeyState(0x72) -band 0x8000) { 
        [SlayerScanner]::Scan()
        [SlayerScanner]::ApplyNeck()
        Start-Sleep -Milliseconds 500
    }
    # F2: Restore
    if ([SlayerScanner]::GetAsyncKeyState(0x71) -band 0x8000) { 
        [SlayerScanner]::Restore()
        Start-Sleep -Milliseconds 500
    }
    # F4: Restore + Exit
    if ([SlayerScanner]::GetAsyncKeyState(0x73) -band 0x8000) { 
        [SlayerScanner]::Restore()
        $running = $false
        Start-Sleep -Milliseconds 500
        break
    }
    Start-Sleep -Milliseconds 100
}
