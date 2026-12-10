# Dot-sourced by the hardened portable smoke check.
if (-not ('ChatterinoMitigationQuery' -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public static class ChatterinoMitigationQuery
{
    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool GetProcessMitigationPolicy(
        IntPtr handle, int policy, out uint flags, UIntPtr length);

    [DllImport("kernel32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool IsUserCetAvailableInEnvironment(uint environment);
}
"@
}

function Get-ChatterinoMitigation {
    param([Diagnostics.Process] $Process)
    $flags = [uint32]0
    $policies = [ordered]@{}
    $policyIds = [ordered]@{ ASLR = 1; CFG = 7; UserShadowStack = 15 }
    foreach ($policy in $policyIds.GetEnumerator()) {
        if (-not [ChatterinoMitigationQuery]::GetProcessMitigationPolicy(
                $Process.Handle, $policy.Value, [ref]$flags, [UIntPtr]::new(4))) {
            throw "GetProcessMitigationPolicy($($policy.Key)) failed with Win32 error $([Runtime.InteropServices.Marshal]::GetLastWin32Error())."
        }
        $policies[$policy.Key] = ('0x{0:X8}' -f $flags)
    }
    $policies.CfgEnabled = [bool]([Convert]::ToUInt32($policies.CFG.Substring(2),16) -band 1)
    $policies.ShadowStackEnabled = [bool]($flags -band 1)
    $policies.ShadowStackStrict = [bool]($flags -band 0x10)
    $policies.SetContextIpValidation = [bool]($flags -band 4)
    $policies.UserCetAvailable = [ChatterinoMitigationQuery]::IsUserCetAvailableInEnvironment(0)
    return [pscustomobject]$policies
}

function New-PortableSocketProbe {
    param([string] $RunDirectory)
    $plugin = Join-Path $RunDirectory 'Plugins/security-smoke'
    $settings = Join-Path $RunDirectory 'Settings'
    New-Item -ItemType Directory -Force "$plugin/data",$settings | Out-Null
    '{"plugins":{"supportEnabled":true,"enabledPlugins":["security-smoke"]}}' |
        Set-Content -LiteralPath "$settings/settings.json"
    @'
{
    "name": "Local hardened build smoke test",
    "description": "Round-trip a static message over loopback TLS",
    "authors": ["Local build verification"],
    "version": "1.0.0",
    "license": "MIT",
    "permissions": [{"type":"Network"},{"type":"FilesystemWrite"}]
}
'@ | Set-Content -LiteralPath "$plugin/info.json"
    @'
local payload = "chatterino-local-tls-echo"
local socket = c2.WebSocket.new("wss://localhost:9050/echo")
socket.on_open = function()
    socket:send_text(payload)
end
socket.on_text = function(data)
    if data == payload then
        local file = assert(io.open("tls-result.txt", "w"))
        file:write(data)
        file:close()
        socket:close()
    end
end
'@ | Set-Content -LiteralPath "$plugin/init.lua"
    Join-Path $plugin 'data/tls-result.txt'
}
