#!/bin/bash
# Universal Voice-to-Text Setup Script - Works with any shell and persists after restart

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Configuration
INSTALL_DIR="$HOME/voice2text"
SCRIPT_NAME="voice_to_text.sh"
SCRIPT_PATH="$INSTALL_DIR/$SCRIPT_NAME"
CONFIG_FILE="$INSTALL_DIR/config"

# Create installation directory
create_install_directory() {
    echo -e "${GREEN}Creating installation directory...${NC}"
    mkdir -p "$INSTALL_DIR"
    mkdir -p "$INSTALL_DIR/tmp"
    mkdir -p "$INSTALL_DIR/logs"
    echo "✅ Directory structure created at $INSTALL_DIR"
}

# Install required packages
install_packages() {
    echo -e "${GREEN}Installing required packages...${NC}"
    if command -v apt &> /dev/null; then
        sudo apt update && sudo apt install -y xbindkeys zenity \
            alsa-utils libnotify-bin ffmpeg curl jq xdotool xclip
    elif command -v dnf &> /dev/null; then
        sudo dnf install -y xbindkeys zenity alsa-utils libnotify ffmpeg curl jq xdotool xclip
    elif command -v pacman &> /dev/null; then
        sudo pacman -S --noconfirm xbindkeys zenity alsa-utils libnotify ffmpeg curl jq xdotool xclip
    else
        echo -e "${YELLOW}Please install required packages manually for your distribution${NC}"
        echo "Required: xbindkeys, zenity, alsa-utils, libnotify, ffmpeg, curl, jq, xdotool, xclip"
        exit 1
    fi
}

# Create the main voice recording script
create_recording_script() {
    echo -e "${GREEN}Creating voice recording script...${NC}"
    cat > "$SCRIPT_PATH" << 'EOF'
#!/bin/bash

# Configuration
INSTALL_DIR="$HOME/voice2text"
PIDFILE="$INSTALL_DIR/tmp/voice_recording.pid"
RECORDING_FILE="$INSTALL_DIR/tmp/current_recording.wav"
COMPRESSED_FILE="$INSTALL_DIR/tmp/current_recording.mp3"
LOG_FILE="$INSTALL_DIR/logs/voice_recorder.log"
TRANSCRIPT_FILE="$INSTALL_DIR/last_transcript.txt"
CONFIG_FILE="$INSTALL_DIR/config"

# Load configuration from file (MOST RELIABLE METHOD)
if [ -f "$CONFIG_FILE" ]; then
    source "$CONFIG_FILE"
fi

# Logging function
log_message() {
    mkdir -p "$(dirname "$LOG_FILE")"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE"
}

# Start recording function
start_recording() {
    # Check API key from config file
    if [ -z "$GEMINI_API_KEY" ]; then
        log_message "ERROR: API key not found"
        notify-send "❌ Error" "Gemini API key not found. Please run setup again." -i dialog-error
        zenity --error --text="Gemini API key not found!\nPlease run the setup script again."
        exit 1
    fi
    
    echo $$ > "$PIDFILE"
    notify-send "🎙️ Recording" "Speak now... (Run again to stop)" -i audio-input-microphone
    log_message "Started recording (API key: ${GEMINI_API_KEY:0:10}...)"
    
    # Record audio using arecord
    arecord -f cd -t wav "$RECORDING_FILE" 2>/dev/null &
    echo $! >> "$PIDFILE"
    
    wait
}

# Stop recording and transcribe
stop_recording() {
    if [ ! -f "$PIDFILE" ]; then
        notify-send "ℹ️ Info" "No recording in progress" -i dialog-information
        return
    fi
    
    # Stop recording
    while read pid; do
        kill $pid 2>/dev/null
    done < "$PIDFILE"
    rm -f "$PIDFILE"
    
    notify-send "⏸️ Processing" "Converting speech to text..." -i emblem-synchronizing
    log_message "Stopped recording, starting transcription"
    
    # Compress audio to reduce upload size
    ffmpeg -i "$RECORDING_FILE" -ar 16000 -ac 1 -ab 32k "$COMPRESSED_FILE" -y 2>/dev/null
    
    # Upload to Gemini and get transcription
    AUDIO_BASE64=$(base64 -w 0 "$COMPRESSED_FILE")
    
    RESPONSE=$(curl -s -X POST \
        "https://generativelanguage.googleapis.com/v1beta/models/gemini-1.5-flash:generateContent?key=$GEMINI_API_KEY" \
        -H 'Content-Type: application/json' \
        -d '{
            "contents": [{
                "parts": [
                    {"text": "Transcribe this audio to text. Return ONLY the transcription without any additional text or formatting:"},
                    {"inline_data": {
                        "mime_type": "audio/mp3",
                        "data": "'"$AUDIO_BASE64"'"
                    }}
                ]
            }],
            "generationConfig": {
                "temperature": 0.2,
                "maxOutputTokens": 8192
            }
        }')
    
    # Extract text from response
    TEXT=$(echo "$RESPONSE" | jq -r '.candidates[0].content.parts[0].text // "Error: Could not transcribe"')
    
    if [ "$TEXT" != "Error: Could not transcribe" ] && [ -n "$TEXT" ]; then
        # Save transcript
        echo "$TEXT" > "$TRANSCRIPT_FILE"
        
        # Type the text at cursor position
        xdotool type --delay 5 "$TEXT"
        
        notify-send "✅ Success" "Text inserted at cursor" -i emblem-default
        log_message "Transcription successful: ${#TEXT} characters"
    else
        notify-send "❌ Error" "Failed to transcribe audio" -i dialog-error
        log_message "Transcription failed: $RESPONSE"
    fi
    
    # Cleanup
    rm -f "$RECORDING_FILE" "$COMPRESSED_FILE"
}

# Show last transcript
show_last_transcript() {
    if [ -f "$TRANSCRIPT_FILE" ]; then
        zenity --text-info --title="Last Transcript" --filename="$TRANSCRIPT_FILE" --editable --width=600 --height=400
    else
        zenity --info --text="No transcript available yet"
    fi
}

# Main logic
case "${1:-toggle}" in
    "toggle")
        if [ -f "$PIDFILE" ]; then
            stop_recording
        else
            start_recording
        fi
        ;;
    "last")
        show_last_transcript
        ;;
    "clipboard")
        if [ -f "$TRANSCRIPT_FILE" ]; then
            cat "$TRANSCRIPT_FILE" | xclip -selection clipboard
            notify-send "📋 Copied" "Last transcript copied to clipboard" -i edit-copy
        else
            notify-send "ℹ️ Info" "No transcript available" -i dialog-information
        fi
        ;;
    *)
        echo "Usage: $0 [toggle|last|clipboard]"
        ;;
esac
EOF
    chmod +x "$SCRIPT_PATH"
    echo "✅ Voice to text script created at $SCRIPT_PATH"
}

# Setup API key with file storage
setup_api_key() {
    echo -e "${GREEN}Setting up Gemini API key...${NC}"
    
    # Check if config already exists
    if [ -f "$CONFIG_FILE" ] && grep -q "GEMINI_API_KEY" "$CONFIG_FILE" 2>/dev/null; then
        source "$CONFIG_FILE"
        echo -e "${YELLOW}API key already exists. Do you want to update it? (y/n)${NC}"
        read -r response
        if [[ ! "$response" =~ ^[Yy]$ ]]; then
            return
        fi
    fi
    
    echo "Please enter your Gemini API key (get it from https://makersuite.google.com/app/apikey):"
    read -r api_key
    
    # Save to config file (MOST RELIABLE METHOD)
    cat > "$CONFIG_FILE" << EOF
# Voice2Text Configuration
export GEMINI_API_KEY='$api_key'
EOF
    chmod 600 "$CONFIG_FILE"  # Secure the file
    
    # Also add to shell configs for convenience
    # Add to .bashrc
    if [ -f ~/.bashrc ]; then
        grep -v "GEMINI_API_KEY" ~/.bashrc > ~/.bashrc.tmp 2>/dev/null || true
        mv ~/.bashrc.tmp ~/.bashrc
        echo "export GEMINI_API_KEY='$api_key'" >> ~/.bashrc
    fi
    
    # Add to .zshrc if exists
    if [ -f ~/.zshrc ]; then
        grep -v "GEMINI_API_KEY" ~/.zshrc > ~/.zshrc.tmp 2>/dev/null || true
        mv ~/.zshrc.tmp ~/.zshrc
        echo "export GEMINI_API_KEY='$api_key'" >> ~/.zshrc
    fi
    
    # Add to .profile for universal access
    if [ -f ~/.profile ]; then
        grep -v "GEMINI_API_KEY" ~/.profile > ~/.profile.tmp 2>/dev/null || true
        mv ~/.profile.tmp ~/.profile
        echo "export GEMINI_API_KEY='$api_key'" >> ~/.profile
    fi
    
    export GEMINI_API_KEY="$api_key"
    echo "✅ API key configured and saved to $CONFIG_FILE"
}

# Create xbindkeys configuration that works universally
create_xbindkeys_config() {
    echo -e "${GREEN}Setting up keyboard shortcuts...${NC}"
    
    # Backup existing config if it exists
    if [ -f ~/.xbindkeysrc ]; then
        cp ~/.xbindkeysrc ~/.xbindkeysrc.backup
        echo "📁 Backed up existing config to ~/.xbindkeysrc.backup"
    fi
    
    # Create wrapper script that always works
    cat > "$INSTALL_DIR/wrapper.sh" << 'EOF'
#!/bin/bash
# Wrapper script to ensure environment is loaded
source "$HOME/voice2text/config" 2>/dev/null
exec "$HOME/voice2text/voice_to_text.sh" "$@"
EOF
    chmod +x "$INSTALL_DIR/wrapper.sh"
    
    # Create xbindkeys config using wrapper
    cat > ~/.xbindkeysrc << EOF
# Voice to Text Hotkeys
# Ctrl+Alt+S - Toggle voice recording
"$INSTALL_DIR/wrapper.sh toggle"
    control+alt + s

# Ctrl+Alt+V - Show last transcript
"$INSTALL_DIR/wrapper.sh last"
    control+alt + v

# Ctrl+Alt+C - Copy last transcript to clipboard
"$INSTALL_DIR/wrapper.sh clipboard"
    control+alt + c
EOF
    
    # Kill existing xbindkeys
    pkill xbindkeys 2>/dev/null
    sleep 1
    
    # Start xbindkeys
    xbindkeys
    
    echo "✅ Keyboard shortcuts configured:"
    echo "   Ctrl+Alt+S - Toggle recording"
    echo "   Ctrl+Alt+V - View last transcript"
    echo "   Ctrl+Alt+C - Copy to clipboard"
}

# Setup autostart with systemd (most reliable)
setup_autostart() {
    echo -e "${GREEN}Setting up autostart...${NC}"
    
    # Method 1: Desktop autostart (for GUI)
    mkdir -p ~/.config/autostart
    cat > ~/.config/autostart/voice2text-xbindkeys.desktop << EOF
[Desktop Entry]
Type=Application
Name=Voice2Text Keyboard Shortcuts
Comment=Start xbindkeys for voice recording
Exec=/usr/bin/xbindkeys
Hidden=false
NoDisplay=false
X-GNOME-Autostart-enabled=true
StartupNotify=false
Terminal=false
EOF
    
    # Method 2: Systemd user service (most reliable)
    mkdir -p ~/.config/systemd/user
    cat > ~/.config/systemd/user/voice2text-xbindkeys.service << EOF
[Unit]
Description=Voice2Text Keyboard Shortcuts
After=graphical-session.target

[Service]
Type=forking
ExecStart=/usr/bin/xbindkeys
ExecStop=/usr/bin/pkill xbindkeys
Restart=on-failure
RestartSec=5s

[Install]
WantedBy=default.target
EOF
    
    # Enable systemd service
    systemctl --user daemon-reload
    systemctl --user enable voice2text-xbindkeys.service
    systemctl --user start voice2text-xbindkeys.service
    
    # Method 3: Add to shell startup (fallback)
    for rc_file in ~/.bashrc ~/.zshrc ~/.profile; do
        if [ -f "$rc_file" ]; then
            grep -v "xbindkeys" "$rc_file" > "${rc_file}.tmp" 2>/dev/null || true
            mv "${rc_file}.tmp" "$rc_file"
            echo "# Start xbindkeys for voice2text if not running" >> "$rc_file"
            echo "pgrep -x xbindkeys > /dev/null || xbindkeys" >> "$rc_file"
        fi
    done
    
    echo "✅ Autostart configured with multiple methods for reliability"
}

# Add to PATH
add_to_path() {
    echo -e "${GREEN}Adding to PATH...${NC}"
    
    # Add to multiple shell configs
    for rc_file in ~/.bashrc ~/.zshrc ~/.profile; do
        if [ -f "$rc_file" ]; then
            if ! grep -q "$INSTALL_DIR" "$rc_file"; then
                echo "export PATH=\"\$PATH:$INSTALL_DIR\"" >> "$rc_file"
            fi
        fi
    done
    
    export PATH="$PATH:$INSTALL_DIR"
    echo "✅ Added to PATH"
}

# Test the installation
test_installation() {
    echo -e "${GREEN}Testing installation...${NC}"
    
    # Check if xbindkeys is running
    if pgrep -x xbindkeys > /dev/null; then
        echo "✅ xbindkeys is running"
    else
        echo "⚠️  xbindkeys not running, attempting to start..."
        xbindkeys
    fi
    
    # Check if config file exists and has API key
    if [ -f "$CONFIG_FILE" ]; then
        source "$CONFIG_FILE"
        if [ -n "$GEMINI_API_KEY" ]; then
            echo "✅ API key is configured (${GEMINI_API_KEY:0:10}...)"
        else
            echo "❌ API key not found in config"
        fi
    else
        echo "❌ Config file not found"
    fi
    
    # Check if wrapper script is executable
    if [ -x "$INSTALL_DIR/wrapper.sh" ]; then
        echo "✅ Wrapper script is executable"
    else
        echo "❌ Wrapper script issue"
    fi
}

# Main installation
main() {
    clear
    echo -e "${GREEN}========================================${NC}"
    echo -e "${GREEN}  Universal Voice-to-Text Setup${NC}"
    echo -e "${GREEN}========================================${NC}"
    echo ""
    
    create_install_directory
    install_packages
    setup_api_key
    create_recording_script
    create_xbindkeys_config
    setup_autostart
    add_to_path
    test_installation
    
    echo ""
    echo -e "${GREEN}========================================${NC}"
    echo -e "${GREEN}✅ Installation Complete!${NC}"
    echo -e "${GREEN}========================================${NC}"
    echo ""
    echo "📁 Installation directory: $INSTALL_DIR"
    echo "📝 Config file: $CONFIG_FILE"
    echo ""
    echo "🎯 Usage:"
    echo "   $SCRIPT_NAME toggle    - Start/stop recording"
    echo "   $SCRIPT_NAME last      - View last transcript"
    echo "   $SCRIPT_NAME clipboard - Copy to clipboard"
    echo ""
    echo "⌨️  Keyboard Shortcuts (work after restart):"
    echo "   Ctrl+Alt+S - Toggle recording"
    echo "   Ctrl+Alt+V - View last transcript"
    echo "   Ctrl+Alt+C - Copy to clipboard"
    echo ""
    echo -e "${YELLOW}Note: The system will work automatically after restart.${NC}"
    echo -e "${YELLOW}To test now, press Ctrl+Alt+S${NC}"
}

# Run main installation
main
