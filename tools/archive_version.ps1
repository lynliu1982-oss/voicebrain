# 每次发版前跑一次：提交 → 打 tag（v<build>）→ 导出源码 zip 存档
#
# 用法（在工程根目录执行）：
#   powershell -ExecutionPolicy Bypass -File tools/archive_version.ps1
#
# 产物：
#   - git tag v<build>            回滚用：git checkout v<build>
#   - D:\app订阅项目\_存档\voicebrain-v<build>-<buildNumber>.zip

$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

# 从 lib/app_version.dart 里取版本号
$versionFile = Join-Path $root 'lib\app_version.dart'
$build = (Select-String -Path $versionFile -Pattern 'static const build = (\d+);').Matches[0].Groups[1].Value
$tag = "v$build"

# 当前已装包的 Bundle Version（pubspec version+buildNumber，仅作存档命名）
$buildNumber = (Select-String -Path (Join-Path $root 'pubspec.yaml') -Pattern 'version: .*\+(\d+)').Matches[0].Groups[1].Value

$archiveDir = 'D:\app订阅项目\_存档'
New-Item -ItemType Directory -Force -Path $archiveDir | Out-Null
$zip = Join-Path $archiveDir "voicebrain-$tag-$buildNumber.zip"

git add -A
git -c core.autocrlf=false commit -m "archive $tag (build $buildNumber)" --allow-empty

if ((git tag -l $tag)) {
  git tag -d $tag | Out-Null
}
git tag -a $tag -m "$tag build $buildNumber"

git archive --format=zip -o $zip HEAD

Write-Output "tag=$tag"
Write-Output "archive=$zip"
