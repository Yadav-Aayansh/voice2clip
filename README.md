# Voice-to-Text

Universal Linux voice recording system with Gemini AI transcription. Record audio with hotkeys, get instant text output at cursor position.

## Features

- **Global hotkeys** - Works in any application
- **Real-time transcription** - Powered by Google Gemini AI
- **Auto-typing** - Text appears at cursor position
- **Persistent setup** - Survives reboots and shell changes
- **Universal compatibility** - Works with any Linux distribution

## Quick Start

```bash
chmod +x setup.sh
./setup.sh
```

Enter your [Gemini API key](https://makersuite.google.com/app/apikey) when prompted.

## Usage

| Shortcut | Action |
|----------|--------|
| `Ctrl+Alt+S` | Toggle recording |
| `Ctrl+Alt+V` | View last transcript |
| `Ctrl+Alt+C` | Copy to clipboard |

**Workflow:**
1. Press `Ctrl+Alt+S` to start recording
2. Speak your text
3. Press `Ctrl+Alt+S` again to stop
4. Text automatically types at cursor position

## Manual Commands

```bash
~/voice2text/voice_to_text.sh toggle     # Start/stop recording
~/voice2text/voice_to_text.sh last       # Show last transcript
~/voice2text/voice_to_text.sh clipboard  # Copy to clipboard
```

## Requirements

- Linux with X11
- Microphone
- Internet connection
- Gemini API key (free tier available)

## Installation Details

The setup script:
- Installs system dependencies (`xbindkeys`, `zenity`, `ffmpeg`, etc.)
- Creates `~/voice2text/` directory structure
- Configures global keyboard shortcuts
- Sets up autostart (systemd + desktop entry)
- Adds API key to shell configs

## Troubleshooting

**Hotkeys not working:**
```bash
pkill xbindkeys && xbindkeys
```

**API key issues:**
```bash
source ~/voice2text/config
echo $GEMINI_API_KEY
```

**Check logs:**
```bash
tail -f ~/voice2text/logs/voice_recorder.log
```

## File Structure

```
~/voice2text/
├── voice_to_text.sh    # Main script
├── wrapper.sh          # Environment loader
├── config              # API key storage
├── logs/               # Error logs
├── tmp/                # Temporary audio files
└── last_transcript.txt # Last transcription
```
