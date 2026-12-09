<#
.SYNOPSIS
  Install the detector: Python virtual environment, packages and models (see detector/README.md).
.EXAMPLE
  .\scripts\setup-detector.ps1
#>
$ErrorActionPreference = 'Stop'
$det = Join-Path (Split-Path $PSScriptRoot -Parent) 'detector'
$venv = Join-Path $det '.venv'
$models = Join-Path $det 'models'

if (-not (Test-Path (Join-Path $venv 'Scripts\python.exe'))) {
  Write-Host 'Creating detector\.venv ...'
  python -m venv $venv
  if ($LASTEXITCODE -ne 0) { throw 'python -m venv failed (Python 3.10+ needed)' }
}
& (Join-Path $venv 'Scripts\python.exe') -m pip install -r (Join-Path $det 'requirements.txt')
if ($LASTEXITCODE -ne 0) { throw 'pip install failed' }

New-Item -ItemType Directory -Force -Path $models | Out-Null
$files = @{
  'dfine_s.onnx'         = 'https://huggingface.co/onnx-community/dfine_s_coco-ONNX/resolve/main/onnx/model.onnx'
  'dfine_config.json'    = 'https://huggingface.co/onnx-community/dfine_s_coco-ONNX/resolve/main/config.json'
  'yamnet.onnx'          = 'https://huggingface.co/zeropointnine/yamnet-onnx/resolve/main/yamnet.onnx'
  'yamnet_class_map.csv' = 'https://huggingface.co/zeropointnine/yamnet-onnx/resolve/main/yamnet_class_map.csv'
}
foreach ($name in $files.Keys) {
  $dest = Join-Path $models $name
  if (Test-Path $dest) { Write-Host "$name already there"; continue }
  Write-Host "Downloading $name ..."
  Invoke-WebRequest -UseBasicParsing -Uri $files[$name] -OutFile $dest
}
Write-Host 'Detector installed. Restart the server to use it.' -ForegroundColor Green
