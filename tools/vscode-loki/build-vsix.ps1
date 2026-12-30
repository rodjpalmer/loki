# Packages tools/vscode-loki into a VS Code .vsix archive (no Node/vsce required).
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$pkg  = Get-Content -Raw -Encoding UTF8 (Join-Path $root 'package.json') | ConvertFrom-Json

$name      = $pkg.name
$version   = $pkg.version
$publisher = $pkg.publisher
$display   = $pkg.displayName
$desc      = $pkg.description
$engine    = $pkg.engines.vscode
$cats      = ($pkg.categories -join ',')

$tagList = New-Object System.Collections.Generic.List[string]
foreach ($k in $pkg.keywords) { [void]$tagList.Add([string]$k) }
[void]$tagList.Add('snippet')
foreach ($l in $pkg.contributes.languages) {
    foreach ($a in $l.aliases) {
        if (-not $tagList.Contains([string]$a)) { [void]$tagList.Add([string]$a) }
    }
    foreach ($ext in $l.extensions) {
        $e = '__ext_' + ($ext.TrimStart('.'))
        if (-not $tagList.Contains($e)) { [void]$tagList.Add($e) }
    }
}
$tags = ($tagList -join ',')

function XmlEscape([string]$s) {
    return [System.Security.SecurityElement]::Escape($s)
}

$manifest = @"
<?xml version="1.0" encoding="utf-8"?>
<PackageManifest Version="2.0.0" xmlns="http://schemas.microsoft.com/developer/vsx-schema/2011" xmlns:d="http://schemas.microsoft.com/developer/vsx-schema-design/2011">
	<Metadata>
		<Identity Language="en-US" Id="$(XmlEscape $name)" Version="$(XmlEscape $version)" Publisher="$(XmlEscape $publisher)" />
		<DisplayName>$(XmlEscape $display)</DisplayName>
		<Description xml:space="preserve">$(XmlEscape $desc)</Description>
		<Tags>$(XmlEscape $tags)</Tags>
		<Categories>$(XmlEscape $cats)</Categories>
		<GalleryFlags>Public</GalleryFlags>
		<Properties>
			<Property Id="Microsoft.VisualStudio.Code.Engine" Value="$(XmlEscape $engine)" />
			<Property Id="Microsoft.VisualStudio.Code.ExtensionDependencies" Value="" />
			<Property Id="Microsoft.VisualStudio.Code.ExtensionPack" Value="" />
			<Property Id="Microsoft.VisualStudio.Code.ExtensionKind" Value="workspace" />
			<Property Id="Microsoft.VisualStudio.Code.LocalizedLanguages" Value="" />
			<Property Id="Microsoft.VisualStudio.Code.EnabledApiProposals" Value="" />
			<Property Id="Microsoft.VisualStudio.Services.GitHubFlavoredMarkdown" Value="true" />
			<Property Id="Microsoft.VisualStudio.Services.Content.Pricing" Value="Free"/>
		</Properties>
		<License>extension/LICENSE.txt</License>
		<Icon>extension/icons/icon.png</Icon>
	</Metadata>
	<Installation>
		<InstallationTarget Id="Microsoft.VisualStudio.Code"/>
	</Installation>
	<Dependencies/>
	<Assets>
		<Asset Type="Microsoft.VisualStudio.Code.Manifest" Path="extension/package.json" Addressable="true" />
		<Asset Type="Microsoft.VisualStudio.Services.Content.Details" Path="extension/readme.md" Addressable="true" />
		<Asset Type="Microsoft.VisualStudio.Services.Content.License" Path="extension/LICENSE.txt" Addressable="true" />
		<Asset Type="Microsoft.VisualStudio.Services.Icons.Default" Path="extension/icons/icon.png" Addressable="true" />
	</Assets>
</PackageManifest>
"@

$contentTypes = '<?xml version="1.0" encoding="utf-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension=".js" ContentType="application/javascript"/><Default Extension=".json" ContentType="application/json"/><Default Extension=".md" ContentType="text/markdown"/><Default Extension=".png" ContentType="image/png"/><Default Extension=".svg" ContentType="image/svg+xml"/><Default Extension=".txt" ContentType="text/plain"/><Default Extension=".vsixmanifest" ContentType="text/xml"/></Types>'

$outFile = Join-Path $root "$name-$version.vsix"
if (Test-Path $outFile) { Remove-Item $outFile -Force }

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$zip = [System.IO.Compression.ZipFile]::Open($outFile, [System.IO.Compression.ZipArchiveMode]::Create)
try {
    function Add-TextEntry([string]$entryPath, [string]$text) {
        $e = $zip.CreateEntry($entryPath, [System.IO.Compression.CompressionLevel]::Optimal)
        $s = $e.Open()
        $w = New-Object System.IO.StreamWriter($s, $utf8NoBom)
        $w.Write($text)
        $w.Dispose()
    }
    function Add-FileEntry([string]$entryPath, [string]$srcPath) {
        $e = $zip.CreateEntry($entryPath, [System.IO.Compression.CompressionLevel]::Optimal)
        $dst = $e.Open()
        $src = [System.IO.File]::OpenRead($srcPath)
        try { $src.CopyTo($dst) } finally { $src.Dispose(); $dst.Dispose() }
    }

    Add-TextEntry 'extension.vsixmanifest' $manifest
    Add-TextEntry '[Content_Types].xml'   $contentTypes

    $files = @(
        @('extension/LICENSE.txt',                      'LICENSE'),
        @('extension/readme.md',                        'README.md'),
        @('extension/extension.js',                     'extension.js'),
        @('extension/language-configuration.json',      'language-configuration.json'),
        @('extension/lasm-language-configuration.json', 'lasm-language-configuration.json'),
        @('extension/package.json',                     'package.json'),
        @('extension/snippets/loki.json',               'snippets\loki.json'),
        @('extension/icons/icon.png',                   'icons\icon.png'),
        @('extension/icons/loki.svg',                   'icons\loki.svg'),
        @('extension/icons/loki-light.svg',             'icons\loki-light.svg'),
        @('extension/syntaxes/loki.tmLanguage.json',    'syntaxes\loki.tmLanguage.json'),
        @('extension/syntaxes/lasm.tmLanguage.json',    'syntaxes\lasm.tmLanguage.json')
    )
    foreach ($pair in $files) {
        Add-FileEntry $pair[0] (Join-Path $root $pair[1])
    }
} finally {
    $zip.Dispose()
}

Write-Host "Built $outFile ($((Get-Item $outFile).Length) bytes)"
