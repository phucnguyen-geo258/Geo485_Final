# ------------------------------------------------------------
# Minimal local web server for testing (static files only, no installs needed).
#     .\scripts\serve.ps1            -> http://localhost:8123/
#     .\scripts\serve.ps1 -Port 5500
# Press Ctrl+C to stop. VS Code Live Server works just as well.
# ------------------------------------------------------------
param([int]$Port = 8123)
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$types = @{ '.html' = 'text/html'; '.js' = 'text/javascript'; '.css' = 'text/css'; '.json' = 'application/json'; '.geojson' = 'application/geo+json'
            '.csv' = 'text/csv'; '.md' = 'text/markdown'; '.png' = 'image/png'; '.jpg' = 'image/jpeg'; '.svg' = 'image/svg+xml'; '.txt' = 'text/plain' }
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://localhost:$Port/")
$listener.Start()
Write-Host "Serving $root at http://localhost:$Port/  (Ctrl+C to stop)"
try {
    while ($listener.IsListening) {
        $context = $listener.GetContext()
        try {
            $relative = [Uri]::UnescapeDataString($context.Request.Url.AbsolutePath).TrimStart('/')
            if ($relative -eq '') { $relative = 'index.html' }
            $path = [IO.Path]::GetFullPath((Join-Path $root $relative))
            # never serve anything outside the project folder
            if ($path.StartsWith($root) -and (Test-Path $path -PathType Leaf)) {
                $bytes = [IO.File]::ReadAllBytes($path)
                $type = $types[[IO.Path]::GetExtension($path).ToLower()]
                $context.Response.ContentType = $(if ($type) { $type } else { 'application/octet-stream' })
                $context.Response.AddHeader('Cache-Control', 'no-cache')
                $context.Response.ContentLength64 = $bytes.Length
                if ($context.Request.HttpMethod -ne 'HEAD') { $context.Response.OutputStream.Write($bytes, 0, $bytes.Length) }
            }
            else { $context.Response.StatusCode = 404 }
        }
        catch { Write-Host ("Request error: " + $_.Exception.Message) }
        finally { try { $context.Response.Close() } catch { } }
    }
}
finally { $listener.Stop() }
