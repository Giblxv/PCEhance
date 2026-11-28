#requires -Version 5.1
$script:WifiGroup = '19cbb8fa-5279-450e-9fac-8a3d5fedd0c1'
$script:WifiSetting = '12bbebe6-58d6-4636-95bb-3217ef867c1a'

function Initialize-WifiPolicy {
    if ('PCEhance.WifiPolicy' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace PCEhance {
    public static class WifiPolicy {
        [StructLayout(LayoutKind.Sequential)]
        private struct Status {
            public byte AC, Battery, Charge, Saver;
            public uint Remaining, Full;
        }
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("kernel32.dll", SetLastError=true)]
        private static extern bool GetSystemPowerStatus(out Status status);
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("powrprof.dll")]
        private static extern uint PowerGetActiveScheme(IntPtr root, out IntPtr scheme);
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("powrprof.dll")]
        private static extern uint PowerReadACValueIndex(IntPtr root, ref Guid scheme, ref Guid group, ref Guid setting, out uint index);
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("powrprof.dll")]
        private static extern uint PowerWriteACValueIndex(IntPtr root, ref Guid scheme, ref Guid group, ref Guid setting, uint index);
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("powrprof.dll")]
        private static extern uint PowerReadPossibleFriendlyName(IntPtr root, ref Guid group, ref Guid setting, uint index, [Out] byte[] buffer, ref uint size);
        public static string Label(Guid group, Guid setting, uint index) {
            byte[] buffer = new byte[4096];
            uint size = (uint)buffer.Length;
            uint error = PowerReadPossibleFriendlyName(IntPtr.Zero, ref group, ref setting, index, buffer, ref size);
            if (error != 0 || size < 2 || size > buffer.Length || size % 2 != 0) return null;
            return System.Text.Encoding.Unicode.GetString(buffer, 0, (int)size).TrimEnd('\0').Trim();
        }
        public static bool OnAC() {
            Status s;
            return GetSystemPowerStatus(out s) && s.AC == 1;
        }
        public static Guid Active() {
            IntPtr p;
            uint error = PowerGetActiveScheme(IntPtr.Zero, out p);
            if (error != 0) throw new Win32Exception((int)error);
            try { return (Guid)Marshal.PtrToStructure(p, typeof(Guid)); }
            finally { Marshal.FreeHGlobal(p); }
        }
        public static uint Read(Guid scheme, Guid group, Guid setting) {
            uint index;
            uint error = PowerReadACValueIndex(IntPtr.Zero, ref scheme, ref group, ref setting, out index);
            if (error != 0) throw new Win32Exception((int)error);
            return index;
        }
        public static void Save(Guid scheme, Guid group, Guid setting, uint index) {
            uint error = PowerWriteACValueIndex(IntPtr.Zero, ref scheme, ref group, ref setting, index);
            if (error != 0) throw new Win32Exception((int)error);
        }
    }
}
'@
}

function Get-WifiPolicySnapshot {
    $ErrorActionPreference = 'Stop'
    $wifi = Get-CimInstance -Namespace root/StandardCimv2 -ClassName MSFT_NetAdapter -Filter 'HardwareInterface = TRUE AND Virtual = FALSE AND InterfaceType = 71 AND InterfaceOperationalStatus = 1' | Select-Object -First 1
    if (!$wifi) { return }
    Initialize-WifiPolicy
    if (![PCEhance.WifiPolicy]::OnAC()) { return }
    $scheme = [PCEhance.WifiPolicy]::Active()
    if ($scheme -eq [guid]::Empty) { return }
    $index = [PCEhance.WifiPolicy]::Read($scheme, $script:WifiGroup, $script:WifiSetting)
    if ($index -notin 1,2,3) { return }
    # Resolve both possible values from the Windows power-settings schema on this PC.
    $current = [PCEhance.WifiPolicy]::Label($script:WifiGroup, $script:WifiSetting, $index)
    $target = [PCEhance.WifiPolicy]::Label($script:WifiGroup, $script:WifiSetting, 0)
    if ($current -and $target -and $current -ne $target) {
        [pscustomobject]@{ Scheme = $scheme; Index = $index; CurrentLabel = $current; TargetLabel = $target }
    }
}

function Get-PCWifiActions {
    [CmdletBinding()]
    param()
    # Optional on devices using Modern Standby. Absent setting or unknown AC: no proposal.
    try { $state = Get-WifiPolicySnapshot } catch { return }
    if (!$state) { return }
    $scheme = $state.Scheme.ToString('D')
    [pscustomobject]@{
        Id = "WifiAC-$scheme-$($state.Index)"
        Title = 'Priorizar desempenho do Wi-Fi na tomada'
        Reason = "Wi-Fi físico conectado. Na tomada, este plano usa $($state.CurrentLabel) (índice $($state.Index)). A opção $($state.TargetLabel) pode reduzir atrasos de economia de energia em adaptadores compatíveis."
        Risk = 'Grava o perfil de desempenho máximo para uso na tomada e pode aumentar o consumo e o calor. A configuração de bateria é preservada. O Windows aplica a política na próxima ativação do plano e o efeito depende do driver.'
        Undo = "powercfg /setacvalueindex $scheme $script:WifiGroup $script:WifiSetting $($state.Index)"
    }
}

function Save-WifiACValue([guid]$Scheme, [ValidateRange(0,3)][int]$Index) {
    [PCEhance.WifiPolicy]::Save($Scheme, $script:WifiGroup, $script:WifiSetting, $Index)
}
function Read-WifiACValue([guid]$Scheme) {
    [PCEhance.WifiPolicy]::Read($Scheme, $script:WifiGroup, $script:WifiSetting)
}

function Get-WifiActionTarget([string]$Id) {
    if ($Id -notmatch '\AWifiAC-([a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12})-([1-3])\z' -or [guid]$Matches[1] -eq [guid]::Empty) {
        throw 'Ação de Wi-Fi inválida.'
    }
    [pscustomobject]@{ Scheme = [guid]$Matches[1]; Previous = [int]$Matches[2] }
}

function Invoke-PCWifiAction {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Id)
    $ErrorActionPreference = 'Stop'
    $target = Get-WifiActionTarget $Id
    $scheme = $target.Scheme
    $previous = $target.Previous
    $now = Get-WifiPolicySnapshot
    if (!$now -or $now.Scheme -ne $scheme -or $now.Index -ne $previous) { throw 'A conexão, a alimentação ou o plano de energia mudou. Verifique novamente.' }
    try { Save-WifiACValue $scheme 0 }
    catch { throw "O Windows não permitiu gravar o ajuste. Você pode revisar as opções avançadas de energia com o administrador. $($_.Exception.GetBaseException().Message)" }
    if ((Read-WifiACValue $scheme) -ne 0) { throw 'O Windows não confirmou o valor de desempenho máximo no plano selecionado. Verifique a política de energia.' }
    return 'O Windows confirmou a gravação do Wi-Fi em desempenho máximo na tomada. A mudança terá efeito quando esse plano voltar a ser ativado.'
}

function Undo-PCWifiAction {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Id)
    $ErrorActionPreference = 'Stop'
    $target = Get-WifiActionTarget $Id
    Initialize-WifiPolicy
    # Query the exact saved scheme, including when a different scheme is now active.
    try { $current = Read-WifiACValue $target.Scheme }
    catch { throw "Não foi possível localizar o ajuste no plano original. $($_.Exception.GetBaseException().Message)" }
    if ($current -ne 0) { throw 'O ajuste do plano original já mudou. A reversão preservou o valor atual.' }
    try { Save-WifiACValue $target.Scheme $target.Previous }
    catch { throw "O Windows não permitiu restaurar o valor anterior do Wi-Fi. $($_.Exception.GetBaseException().Message)" }
    if ((Read-WifiACValue $target.Scheme) -ne $target.Previous) { throw 'O Windows não confirmou a restauração do valor anterior. Verifique as opções de energia.' }
    return "O Windows confirmou o índice anterior $($target.Previous) para o Wi-Fi na tomada. O valor terá efeito na próxima ativação do plano original."
}

Export-ModuleMember -Function Get-PCWifiActions,Invoke-PCWifiAction,Undo-PCWifiAction
