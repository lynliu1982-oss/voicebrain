# Archive current version: commit -> tag v<build> -> export source zip.
#
# Usage (from project root):
#   powershell -ExecutionPolicy Bypass -File tools/archive_version.ps1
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

# Read version build number from lib/app_version.dart
$versionFile = Join-Path $root 'lib\app_version.dart'
$build = (Select-String -Path $versionFile -Pattern 'static const build = (\d+);').Matches[0].Groups[1].Value
$tag = "v$build"

# Bundle build number from pubspec.yaml (used for archive file name only)
$pubspec = Join-Path $root 'pubspec.yaml'
$buildNumber = (Select-String -Path $pubspec -Pattern 'version: .*\+(\d+)').Matches[0].Groups[1].Value

$archiveDir = Join-Path 'D:\app订阅项目' '_存档'
New-Item -ItemType Directory -Force -Path $archiveDir | Out-Null
$zip = Join-Path $archiveDir ("voicebrain-$tag-$buildNumber.zip")

git add -A
git -c core.autocrlf=false commit -m "archive $tag (build $buildNumber)" --allow-empty

if ((git tag -l $tag)) {
  git tag -d $tag | Out-Null
}
git tag -a $tag -m "$tag build $buildNumber"

git archive --format=zip -o $zip HEAD

Write-Output "tag=$tag"
Write-Output "archive=$zip"
