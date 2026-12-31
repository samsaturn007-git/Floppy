# Single-file verb for the classic menu. Explorer launches the app, then exits
# the command handler. No content, provider or shell plugin runs in Explorer.
function Set-FloppyExplorerCommand([string]$exe, [bool]$enable) {
    $registry = [Microsoft.Win32.Registry]::CurrentUser
    $path = 'Software\Classes\*\shell\Floppy.QuickActions'
    $command = '"' + $exe + '" --floppy-actions "%1"'
    $item = $registry.OpenSubKey($path, $true)
    if ($null -eq $item) {
        if (!$enable) {return}
        $item = $registry.CreateSubKey($path)
    }
    try {
        $child = $item.OpenSubKey('command', $true)
        if ($null -ne $child) {
            try {
                $owned = $child.GetValue('') -eq $command -and
                    $item.GetValue('') -eq 'Floppy Quick Actions' -and
                    $item.GetValue('Icon') -eq ('"' + $exe + '",0') -and
                    $item.GetValue('MultiSelectModel') -eq 'Single' -and
                    $child.ValueCount -eq 1 -and $child.SubKeyCount -eq 0 -and
                    $item.ValueCount -eq 3 -and $item.SubKeyCount -eq 1
            } finally { $child.Dispose() }
            if (!$owned) {throw 'Explorer command has a different owner or was changed.'}
            if ($enable) {return}
            $item.DeleteSubKey('command')
        } else {
            if (!$enable -or $item.ValueCount -or $item.SubKeyCount) {throw 'Unrecognized Explorer command.'}
            $item.SetValue('', 'Floppy Quick Actions')
            $item.SetValue('Icon', ('"' + $exe + '",0'))
            $item.SetValue('MultiSelectModel', 'Single')
            $child = $item.CreateSubKey('command')
            try { $child.SetValue('', $command) } finally { $child.Dispose() }
            return
        }
    } finally { $item.Dispose() }
    $registry.DeleteSubKey($path)
}
