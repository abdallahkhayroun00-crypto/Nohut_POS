# Pictures of the real Setup pages, taken
# on the isolated CI machine for visual review. Installs nothing: it stops at
# the page before "Kur".
param(
    [Parameter(Mandatory)] [string] $SetupFile,
    [Parameter(Mandatory)] [string] $OutputDir
)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'Runs only on an isolated GitHub Actions runner.' }
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$out = (New-Item -ItemType Directory -Path $OutputDir -Force).FullName

function Save-Screen([string] $Name) {
    $area = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $image = New-Object System.Drawing.Bitmap $area.Width, $area.Height
    $graphics = [System.Drawing.Graphics]::FromImage($image)
    $graphics.CopyFromScreen($area.Location, [System.Drawing.Point]::Empty, $area.Size)
    $image.Save((Join-Path $out "$Name.png"), [System.Drawing.Imaging.ImageFormat]::Png)
    $graphics.Dispose(); $image.Dispose()
}

$setup = Start-Process -FilePath (Resolve-Path $SetupFile).Path -ArgumentList '/LANG=turkish' -PassThru
try {
    Start-Sleep -Seconds 12
    Save-Screen 'setup-1-hosgeldiniz'
    $shell = New-Object -ComObject WScript.Shell
    foreach ($page in @('setup-2', 'setup-3', 'setup-4')) {
        # Alt+I is "İleri" in some translations; Enter presses the default button.
        $null = $shell.AppActivate($setup.Id)
        $title = Get-Process | Where-Object { $_.MainWindowTitle -like '*Nohut Falafel*' } | Select-Object -First 1
        if ($title) { $null = $shell.AppActivate($title.Id) }
        Start-Sleep -Milliseconds 600
        if ($page -eq 'setup-4') { break }
        [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
        Start-Sleep -Seconds 2
        Save-Screen $page
    }
} finally {
    Get-Process | Where-Object { $_.ProcessName -like 'NohutFalafelPOS-Setup*' } | Stop-Process -Force -ErrorAction SilentlyContinue
}
