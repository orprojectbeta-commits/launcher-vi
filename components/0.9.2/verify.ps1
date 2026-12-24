$ErrorActionPreference="Stop"
$repo=(Resolve-Path ./source).Path
$launcherDir=Join-Path $repo launcher
$shaderSource = Join-Path $repo 'shaders\replace'
$shaderOutput = Join-Path $repo 'target\shader-replace'
# Exclude shaders listed in RETIRED (crates/larp-gpu/src/retired_shaders.rs) so clean installs
# do not ship retired replacements or log "is retired" lines on boot (#227).
$shaderReplaceRs = Get-Content -Raw -LiteralPath (Join-Path $repo 'crates\larp-gpu\src\retired_shaders.rs')
# Fail closed if the Rust format changes, even if some entries still look valid.
$retiredBlocks = [regex]::Matches(($shaderReplaceRs -replace '(?m)//.*$', ''),
    '(?ms)^[ \t]*const RETIRED:\s*&\[&str\]\s*=\s*&\[(.*?)\];')
if ($retiredBlocks.Count -ne 1) { throw 'Expected one RETIRED shader list in retired_shaders.rs.' }
$retiredBlock = $retiredBlocks[0].Groups[1].Value.Trim() -replace ',$', ''
$retiredShaders = foreach ($entry in $retiredBlock.Split(',')) {
    if ($entry.Trim() -cnotmatch '^"([0-9a-f]{16}\.(?:compute|pixel|vertex|mesh))"$') {
        throw "Invalid or empty RETIRED shader entry in retired_shaders.rs: '$entry'."
    }
    $Matches[1]
}
$latestInclude = Get-ChildItem -LiteralPath (Join-Path $repo 'shaders') -File -Recurse |
    Where-Object Extension -In '.hlsli', '.h' |
    Sort-Object LastWriteTimeUtc -Descending |
    Select-Object -First 1
$sources = @(Get-ChildItem -LiteralPath $shaderSource -File |
    Where-Object Extension -In '.hlsl', '.views', '.interface', '.cbvs', '.srvs', '.tsrvs', '.tuavs' |
    Where-Object {
        $stem = [IO.Path]::GetFileNameWithoutExtension($_.Name).ToLowerInvariant()
        $retiredShaders -notcontains $stem
    })
if (-not ($sources | Where-Object Extension -EQ '.hlsl')) { throw 'No replacement shader sources found.' }

function Get-ShaderOutput([IO.FileInfo]$source, [string]$name) {
    $path = Join-Path $shaderOutput $name
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing shader output '$path'." }
    $output = Get-Item -LiteralPath $path
    if ($source.Extension -eq '.hlsl') {
        if ($output.Length -lt 32 -or $output.LastWriteTimeUtc -lt $source.LastWriteTimeUtc -or
            ($latestInclude -and $output.LastWriteTimeUtc -lt $latestInclude.LastWriteTimeUtc)) {
            throw "Shader output '$path' is incomplete or stale. Rebuild before packaging."
        }
    } elseif ((Get-FileHash -LiteralPath $path).Hash -ne (Get-FileHash -LiteralPath $source.FullName).Hash) {
        throw "Shader metadata '$path' differs from its source. Rebuild before packaging."
    }
    $output
}

# Only this compute shader has an unoptimized Blackwell variant. Keep the
# relative paths explicit so an old or unrelated output cannot enter the ZIP.
$shadowName = '191ecaed66eea3b1.compute.dxil'
$shaderFiles = [ordered]@{}
foreach ($source in $sources) {
    $name = if ($source.Extension -eq '.hlsl') {
        [IO.Path]::ChangeExtension($source.Name, '.dxil')
    } else {
        $source.Name
    }
    $shaderFiles[$name] = Get-ShaderOutput $source $name
    if ($name -eq $shadowName) {
        $odName = "nvidia-od/$shadowName"
        $od = Get-ShaderOutput $source $odName
        if ((Get-FileHash -LiteralPath $od.FullName).Hash -eq (Get-FileHash -LiteralPath $shaderFiles[$name].FullName).Hash) {
            throw "Blackwell shader '$odName' is identical to the optimized shader. Rebuild before packaging."
        }
        $shaderFiles[$odName] = $od
    }
}

# Verify launcher/src-tauri/src/pcsetup.rs SHADER_PACK_SHA256 matches the compiled
# shader pack (name, NUL, raw file SHA-256 in ordinal byte order) so a release can
# never ship with a stale fingerprint that flags healthy installs as "Fix needed".
$pcsetupPath = Join-Path $launcherDir 'src-tauri\src\pcsetup.rs'
$pcsetupMatches = [regex]::Matches(
    (Get-Content -Raw -LiteralPath $pcsetupPath),
    '(?m)^[ \t]*const SHADER_PACK_SHA256:\s*&str\s*=\s*"([0-9a-f]{64})";'
)
if ($pcsetupMatches.Count -ne 1) {
    throw "Expected one SHADER_PACK_SHA256 constant in '$pcsetupPath'."
}
$pinnedShaderPack = $pcsetupMatches[0].Groups[1].Value
$sortedShaderNames = [string[]]@($shaderFiles.Keys)
[Array]::Sort($sortedShaderNames, [StringComparer]::Ordinal)
$packHasher = [Security.Cryptography.IncrementalHash]::CreateHash([Security.Cryptography.HashAlgorithmName]::SHA256)
$fileHasher = [Security.Cryptography.SHA256]::Create()
try {
    $nulByte = [byte[]]@(0)
    foreach ($shaderName in $sortedShaderNames) {
        $nameBytes = [Text.Encoding]::UTF8.GetBytes($shaderName)
        $stream = [IO.File]::OpenRead($shaderFiles[$shaderName].FullName)
        try { $digest = $fileHasher.ComputeHash($stream) } finally { $stream.Dispose() }
        $packHasher.AppendData($nameBytes)
        $packHasher.AppendData($nulByte)
        $packHasher.AppendData($digest)
    }
    $actualShaderPack = ([BitConverter]::ToString($packHasher.GetHashAndReset()) -replace '-', '').ToLowerInvariant()
} finally {
    $packHasher.Dispose()
    $fileHasher.Dispose()
}
if ($actualShaderPack -cne $pinnedShaderPack) {
    throw "SHADER_PACK_SHA256 in '$pcsetupPath' ($pinnedShaderPack) disagrees with compiled shader-replace ($actualShaderPack). Update SHADER_PACK_SHA256 before packaging."
}
$shaderFiles.Keys|Set-Content ./shaders.txt -Encoding ascii
$actualShaderPack
