param(
  # Bundle build number used for the archive file name (e.g. 3629).
  # Defaults to the number in pubspec.yaml.
  [string]$BuildNumber = ''
)

# Archive current version: commit -> tag v<build> -> export source zip.
#
# Usage (from project root):
#   powershell -ExecutionPolicy Bypass -File tools/archive_version.ps1 -BuildNumber 3629
#
# Output:
#   - git tag v<build>  (rollback: git checkout v<build>)
#   - D:\app订阅项目\_存档\voicebrain-v<build>-<buildNumber>.zip

$ErrorActionPreference = 'Stop'

$root = (Get-Location).Path
if (-not (Test-Path (Join-Path $root 'lib\app_version.dart'))) {
  $abs = (Resolve-Path -LiteralPath $PSCommandPath).Path
  $root = Split-Path -Parent (Split-Path -Parent $abs)
}
Set-Location -LiteralPath $root

$versionFile = Join-Path $root 'lib\app_version.dart'
$build = (Select-String -Path $versionFile -Pattern 'static const build = (\d+);').Matches[0].Groups[1].Value
$tag = "v$build"

if ([string]::IsNullOrWhiteSpace($BuildNumber)) {
  $pubspec = Join-Path $root 'pubspec.yaml'
  $BuildNumber = (Select-String -Path $pubspec -Pattern 'version: .*\+(\d+)').Matches[0].Groups[1].Value
}

$archiveRoot = 'D:\app订阅项目'
$archiveDir = Join-Path $archiveRoot '_存档'
New-Item -ItemType Directory -Force -Path $archiveDir | Out-Null
$zip = Join-Path $archiveDir ("voicebrain-$tag-$BuildNumber.zip")

git add -A
git -c core.autocrlf=false commit -m "archive $tag (build $BuildNumber)" --allow-empty

if ((git tag -l $tag)) {
  git tag -d $tag | Out-Null
}
git tag -a $tag -m "$tag build $BuildNumber"

git archive --format=zip -o $zip HEAD

# Push to GitHub private repo when a remote is configured.
# Repo: https://github.com/<user>/voicebrain (Private)
$remotes = git remote
if ($remotes -match 'origin') {
  git push origin main 2>&1 | Out-Host
  git push origin $tag 2>&1 | Out-Host
  Write-Output "pushed=origin"
} else {
  Write-Output "pushed=none (no origin remote yet)"
}

Write-Output "tag=$tag"
Write-Output "archive=$zip"
