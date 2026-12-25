$AgentApps = [ordered]@{
    ChatGPT = @{ Label='ChatGPT'; Entry='ChatGPT-Proxy.exe'; DefaultName='ChatGPT (Proxy)'; Icon='codex.ico'; Sources=@('ChatGPT'); Cli=$false }
    CodexCli = @{ Label='Codex CLI'; Entry='Codex-Proxy.exe'; DefaultName='Codex (Proxy)'; Icon='codex.ico'; Sources=@('CodexCli', 'ChatGPT'); Cli=$true }
    ClaudeCode = @{ Label='Claude Code'; Entry='ClaudeCode-Proxy.exe'; DefaultName='Claude Code (Proxy)'; Icon='claude.ico'; Sources=@('ClaudeCode', 'ClaudeApp'); Cli=$true }
    ClaudeApp = @{ Label='Claude Desktop'; Entry='Claude-App-Proxy.exe'; DefaultName='Claude Code GUI (Proxy)'; Icon='claude-gui.ico'; Sources=@('ClaudeApp'); Cli=$false }
    Gemini = @{ Label='Gemini'; Entry='Gemini-Proxy.exe'; DefaultName='Gemini (Proxy)'; Icon='gemini.ico'; Sources=@('Gemini'); Cli=$false }
    Antigravity = @{ Label='Antigravity'; Entry='Antigravity-Proxy.exe'; DefaultName='Antigravity (Proxy)'; Icon='antigravity.ico'; Sources=@('Antigravity'); Cli=$false }
    AgyCli = @{ Label='Antigravity CLI'; Entry='Agy-Proxy.exe'; DefaultName='Antigravity CLI (Proxy)'; Icon='antigravity.ico'; Sources=@('AgyCli', 'Antigravity'); Cli=$true }
    GrokBuild = @{ Label='Grok Build'; Entry='GrokBuild-Proxy.exe'; DefaultName='Grok Build (Proxy)'; Icon='grok.ico'; Sources=@('GrokBuild', 'GrokApp'); Cli=$true }
    GrokApp = @{ Label='Grok Desktop'; Entry='Grok-App-Proxy.exe'; DefaultName='Grok Build GUI (Proxy)'; Icon='grok-gui.ico'; Sources=@('GrokApp'); Cli=$false }
}
