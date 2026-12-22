# Standalone lab adaptation of Omnissa ConfigureOOBEUnattend.
# Run in elevated Windows PowerShell on the source image only.
# Does not invoke Sysprep or change the live Administrator password.
#Requires -RunAsAdministrator
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$path = Join-Path $env:ProgramData 'Amazon\EC2Launch\sysprep\unattend.xml'
if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing EC2Launch answer file: $path" }
$doc = New-Object System.Xml.XmlDocument
$doc.PreserveWhitespace = $true
$doc.Load($path)
$uri = 'urn:schemas-microsoft-com:unattend'
$ns = New-Object System.Xml.XmlNamespaceManager($doc.NameTable)
$ns.AddNamespace('u',$uri)
$base = "//u:settings[@pass='oobeSystem']/u:component"
$shell = $doc.SelectSingleNode("$base[@name='Microsoft-Windows-Shell-Setup']",$ns)
if (!$shell) { throw 'Missing oobeSystem Shell-Setup component.' }
function Set-AnswerValue($parent,[string]$relativePath,[string]$value) {
    foreach ($part in $relativePath.Split('/')) {
        $node = $parent.SelectSingleNode("u:$part",$ns)
        if (!$node) { $node = $doc.CreateElement($part,$uri); [void]$parent.AppendChild($node) }
        $parent = $node
    }
    $parent.InnerText = $value
}
$backup = "$path.$(Get-Date -Format yyyyMMdd-HHmmss-fff).bak"
Copy-Item -LiteralPath $path -Destination $backup
Write-Host "Backup: $backup"
$random = [Security.Cryptography.RandomNumberGenerator]::Create()
try { $bytes = New-Object byte[] 18; $random.GetBytes($bytes) } finally { $random.Dispose() }
$pw = [Convert]::ToBase64String($bytes) + 'aA1!'
$shellValues = [ordered]@{
    'UserAccounts/AdministratorPassword/Value' = $pw
    'UserAccounts/AdministratorPassword/PlainText' = 'true'
    'AutoLogon/Username' = 'Administrator'
    'AutoLogon/Enabled' = 'true'
    'AutoLogon/LogonCount' = '1'
    'AutoLogon/Password/Value' = $pw
    'AutoLogon/Password/PlainText' = 'true'
    'OOBE/HideEULAPage' = 'true'
    'OOBE/ProtectYourPC' = '3'
    'OOBE/HideWirelessSetupInOOBE' = 'true'
    'OOBE/HideOnlineAccountScreens' = 'true'
    'OOBE/NetworkLocation' = 'Work'
}
foreach ($key in $shellValues.Keys) { Set-AnswerValue $shell $key $shellValues[$key] }
$intl = $shell.ParentNode.SelectSingleNode("u:component[@name='Microsoft-Windows-International-Core']",$ns)
if (!$intl) {
    $intl = $doc.CreateElement('component',$uri)
    $attributes = @{name='Microsoft-Windows-International-Core';processorArchitecture='amd64';publicKeyToken='31bf3856ad364e35';language='neutral';versionScope='nonSxS'}
    foreach ($key in $attributes.Keys) { $intl.SetAttribute($key,$attributes[$key]) }
    [void]$shell.ParentNode.AppendChild($intl)
}
$locale = @{InputLocale='0409:00000409';SystemLocale='en-US';UILanguage='en-US';UserLocale='en-US'}
foreach ($key in $locale.Keys) { Set-AnswerValue $intl $key $locale[$key] }
try {
    $doc.Save($path)
    $doc.Load($path)
    foreach ($group in @(@{Name='Microsoft-Windows-Shell-Setup';Values=$shellValues},@{Name='Microsoft-Windows-International-Core';Values=$locale})) {
        foreach ($key in $group.Values.Keys) {
            $relative = ($key.Split('/') | ForEach-Object { "u:$_" }) -join '/'
            $node = $doc.SelectSingleNode("$base[@name='$($group.Name)']/$relative",$ns)
            if (!$node -or $node.InnerText -cne $group.Values[$key]) { throw "Validation failed: $key" }
            Write-Host "Validated: $key"
        }
    }
} catch {
    Copy-Item -LiteralPath $backup -Destination $path -Force
    throw
} finally { $pw = $null; $shellValues.Clear(); [Array]::Clear($bytes,0,$bytes.Length) }
Write-Host 'OOBE configuration saved and validated. Sysprep has NOT been run.'
Write-Warning 'Answer file contains a temporary plaintext password. Protect it and its backups; do not publish or log their contents.'
