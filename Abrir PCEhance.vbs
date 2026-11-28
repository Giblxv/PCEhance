Option Explicit
Dim sh, fs, root, q, cmd, code
Set sh = CreateObject("WScript.Shell")
Set fs = CreateObject("Scripting.FileSystemObject")
root = fs.GetParentFolderName(WScript.ScriptFullName)
q = Chr(34)
sh.Environment("PROCESS")("PCEHANCE_PANEL") = fs.BuildPath(root, "Painel.ps1")
cmd = q & sh.ExpandEnvironmentStrings("%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe") & q & " -NoLogo -NoProfile -STA -WindowStyle Hidden -Command " & q & "$ErrorActionPreference='Stop'; try { $p=@(Get-ExecutionPolicy -List | Where-Object { $_.ExecutionPolicy -ne 'Undefined' }); if ($p.Count -eq 0 -and (Get-ExecutionPolicy) -eq 'Restricted') { Set-ExecutionPolicy -Scope Process -ExecutionPolicy RemoteSigned -Force }; & $env:PCEHANCE_PANEL } catch { Add-Type -AssemblyName PresentationFramework; [void][Windows.MessageBox]::Show($_.Exception.Message,'PCEhance','OK','Error'); exit 1 }" & q
code = sh.Run(cmd, 0, True)
If code <> 0 Then WScript.Quit code
