param([Parameter(Mandatory)][string]$Destination)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$sizes = @(16,24,32,48,64,128,256)
$images = New-Object 'Collections.Generic.List[byte[]]'
foreach ($size in $sizes) {
    $bitmap = [Drawing.Bitmap]::new($size,$size)
    $g = [Drawing.Graphics]::FromImage($bitmap)
    $stream = [IO.MemoryStream]::new()
    $bg = [Drawing.SolidBrush]::new([Drawing.ColorTranslator]::FromHtml('#13273D'))
    $line = [Drawing.Pen]::new([Drawing.ColorTranslator]::FromHtml('#56E5C1'),3)
    try {
        $g.SmoothingMode = 'AntiAlias'
        $g.ScaleTransform($size/40.0,$size/40.0)
        $g.FillEllipse($bg,0,0,40,40)
        $g.DrawPolygon($line,[Drawing.Point[]]@([Drawing.Point]::new(9,27),[Drawing.Point]::new(20,9),[Drawing.Point]::new(31,27)))
        $g.FillEllipse($line.Brush,5,23,8,8)
        $g.FillEllipse($line.Brush,27,23,8,8)
        $g.FillEllipse([Drawing.Brushes]::White,16,5,8,8)
        $bitmap.Save($stream,[Drawing.Imaging.ImageFormat]::Png)
        $images.Add($stream.ToArray())
    } finally { $stream.Dispose(); $g.Dispose(); $bitmap.Dispose(); $bg.Dispose(); $line.Dispose() }
}
$writer = [IO.BinaryWriter]::new([IO.File]::Create($Destination))
try {
    $writer.Write([uint16]0); $writer.Write([uint16]1); $writer.Write([uint16]$sizes.Count)
    $offset = 6 + 16 * $sizes.Count
    for ($i=0;$i -lt $sizes.Count;$i++) {
        $width = [byte]($sizes[$i] % 256)
        $writer.Write($width); $writer.Write($width); $writer.Write([uint16]0)
        $writer.Write([uint16]1); $writer.Write([uint16]32)
        $writer.Write([int]$images[$i].Length); $writer.Write([int]$offset)
        $offset += $images[$i].Length
    }
    foreach ($image in $images) { $writer.Write($image) }
} finally { $writer.Dispose() }
