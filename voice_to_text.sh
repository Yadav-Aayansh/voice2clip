#!/bin/bash
# Setup script for voice recording with direct text insertion via Gemini AI

# Install required packages
install_packages() {
    echo "Installing required packages..."
    if command -v apt &> /dev/null; then
        sudo apt update && sudo apt install -y xbindkeys xbindkeys-config zenity \
            alsa-utils libnotify-bin ffmpeg curl jq xdotool xclip
    elif command -v yum &> /dev/null; then
        sudo yum install -y xbindkeys zenity alsa-utils libnotify ffmpeg curl jq xdotool xclip
    elif command -v pacman &> /dev/null; then
        sudo pacman -S xbindkeys zenity alsa-utils libnotify ffmpeg curl jq xdotool xclip
    elif command -v dnf &> /dev/null; then
        sudo dnf install -y xbindkeys zenity alsa-utils libnotify ffmpeg curl jq xdotool xclip
    else
        echo "Please install required packages manually for your distribution"
        exit 1
    fi
}

# Setup API key function
setup_api_key() {
    # Check if API key already exists in bashrc
    if grep -q "GEMINI_API_KEY" ~/.bashrc 2>/dev/null; then
        echo "✅ Gemini API key already configured in ~/.bashrc"
        # Source it for current session
        source ~/.bashrc
        return 0
    fi
    
    echo ""
    echo "🔑 Gemini API Key Setup"
    echo "========================"
    echo "Get your free API key from: https://makersuite.google.com/app/apikey"
    echo ""
    
    read -p "Enter your Gemini API key: " -s API_KEY
    echo ""
    
    if [ -z "$API_KEY" ]; then
        echo "❌ No API key entered. Transcription will not work without it."
        read -p "Continue without API key? (y/n): " -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            exit 1
        fi
        return 1
    fi
    
    # Save to bashrc
    echo "" >> ~/.bashrc
    echo "# Gemini API Key for voice transcription" >> ~/.bashrc
    echo "export GEMINI_API_KEY='$API_KEY'" >> ~/.bashrc
    
    # Also save to zshrc if it exists
    if [ -f ~/.zshrc ]; then
        echo "" >> ~/.zshrc
        echo "# Gemini API Key for voice transcription" >> ~/.zshrc
        echo "export GEMINI_API_KEY='$API_KEY'" >> ~/.zshrc
    fi
    
    # Export for current session
    export GEMINI_API_KEY="$API_KEY"
    
    echo "✅ API key saved!"
    
    return 0
}

# Create the voice recording and transcription script
create_recording_script() {
    cat > ~/voice_to_text.sh << 'EOF'
#!/bin/bash

# Configuration
PIDFILE="/tmp/voice_recording.pid"
RECORDING_FILE="/tmp/current_recording.wav"
COMPRESSED_FILE="/tmp/current_recording.mp3"
LOG_FILE="/tmp/voice_recorder.log"
TRANSCRIPT_FILE="/tmp/last_transcript.txt"

# Source bashrc to get API key
[ -f ~/.bashrc ] && source ~/.bashrc

# Logging function
log_message() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE"
}

# Function to transcribe audio using Gemini
transcribe_with_gemini() {
    local audio_file="$1"
    local output_file="$2"
    
    # Check for API key
    if [ -z "$GEMINI_API_KEY" ]; then
        notify-send "❌ Error" "GEMINI_API_KEY not found!" -i dialog-error
        log_message "ERROR: API key not found"
        return 1
    fi
    
    log_message "Starting transcription for file: $audio_file"
    
    # Convert to MP3
    local mp3_file="/tmp/audio_for_gemini.mp3"
    ffmpeg -i "$audio_file" -ar 16000 -ac 1 -ab 32k "$mp3_file" -y > /dev/null 2>&1
    
    if [ ! -f "$mp3_file" ]; then
        log_message "ERROR: Failed to convert to MP3"
        return 1
    fi
    
    # Convert to base64
    audio_base64=$(base64 -w 0 "$mp3_file")
    
    # Create request JSON
    cat > /tmp/gemini_request.json << EOJSON
{
  "contents": [{
    "parts": [
      {
        "inline_data": {
          "mime_type": "audio/mp3",
          "data": "$audio_base64"
        }
      },
      {
        "text": "Please transcribe this audio recording to text. Output only the transcription without any additional text or formatting."
      }
    ]
  }],
  "generationConfig": {
    "temperature": 0.2,
    "topK": 40,
    "topP": 0.95,
    "maxOutputTokens": 8192
  }
}
EOJSON
    
    # Send request to Gemini API
    response=$(curl -s -X POST \
        -H "Content-Type: application/json" \
        -H "x-goog-api-key: $GEMINI_API_KEY" \
        -d @/tmp/gemini_request.json \
        "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent" 2>&1)
    
    # Log response for debugging
    echo "$response" > /tmp/gemini_response.json
    
    # Extract transcription
    transcription=$(echo "$response" | jq -r '.candidates[0].content.parts[0].text' 2>/dev/null)
    
    if [ ! -z "$transcription" ] && [ "$transcription" != "null" ]; then
        echo "$transcription" > "$output_file"
        log_message "Transcription successful"
        rm -f "$mp3_file" /tmp/gemini_request.json
        return 0
    else
        error_msg=$(echo "$response" | jq -r '.error.message' 2>/dev/null)
        if [ ! -z "$error_msg" ] && [ "$error_msg" != "null" ]; then
            log_message "API Error: $error_msg"
            notify-send "❌ API Error" "$error_msg" -i dialog-error
        else
            log_message "Failed to extract transcription"
            notify-send "❌ Error" "Failed to transcribe audio" -i dialog-error
        fi
        rm -f "$mp3_file" /tmp/gemini_request.json
        return 1
    fi
}

# Function to type text at cursor position
insert_text_at_cursor() {
    local text="$1"
    
    # Save current window ID
    CURRENT_WINDOW=$(xdotool getactivewindow)
    
    # Small delay to ensure we're typing in the right window
    sleep 0.2
    
    # Method 1: Try typing with xdotool (works in most applications)
    xdotool type --delay 1 "$text"
    
    # Also copy to clipboard as backup
    echo -n "$text" | xclip -selection clipboard
    
    log_message "Text inserted at cursor position"
}

# Function to start recording
start_recording() {
    # Check if already recording
    if [ -f "$PIDFILE" ]; then
        stop_recording
        return
    fi
    
    log_message "Starting recording"
    
    # Check if microphone is available
    if ! arecord -l | grep -q "card"; then
        notify-send "❌ Error" "No microphone detected!" -i dialog-error
        log_message "ERROR: No microphone detected"
        return
    fi
    
    # Remember the active window before recording
    echo $(xdotool getactivewindow) > /tmp/voice_active_window
    
    # Start recording
    arecord -f S16_LE -r 16000 -c 1 "$RECORDING_FILE" > /dev/null 2>&1 &
    RECORD_PID=$!
    
    # Check if recording started
    sleep 0.5
    if ! kill -0 $RECORD_PID 2>/dev/null; then
        notify-send "❌ Error" "Failed to start recording!" -i dialog-error
        log_message "ERROR: Failed to start recording"
        rm -f "$PIDFILE"
        return
    fi
    
    echo $RECORD_PID > "$PIDFILE"
    log_message "Recording started with PID: $RECORD_PID"
    
    # Send notification
    notify-send "🎤 Recording..." "Press Ctrl+Alt+S to stop and insert text" -i audio-input-microphone -t 2000
}

# Function to stop recording and insert text
stop_recording() {
    if [ ! -f "$PIDFILE" ]; then
        notify-send "⚠️ Warning" "No recording in progress!" -i dialog-warning
        return
    fi
    
    log_message "Stopping recording"
    
    # Read PID
    RECORD_PID=$(cat "$PIDFILE")
    
    # Stop recording
    if kill -0 $RECORD_PID 2>/dev/null; then
        kill -TERM $RECORD_PID 2>/dev/null
        sleep 1
        kill -0 $RECORD_PID 2>/dev/null && kill -KILL $RECORD_PID 2>/dev/null
    fi
    
    # Check recording file
    if [ ! -f "$RECORDING_FILE" ]; then
        notify-send "❌ Error" "Recording file not found!" -i dialog-error
        log_message "ERROR: Recording file not found"
        rm -f "$PIDFILE"
        return
    fi
    
    FILE_SIZE_BYTES=$(stat -c%s "$RECORDING_FILE" 2>/dev/null || echo "0")
    if [ "$FILE_SIZE_BYTES" -lt 1000 ]; then
        notify-send "⚠️ Warning" "Recording too short! Try again." -i dialog-warning
        log_message "ERROR: Recording too small: ${FILE_SIZE_BYTES} bytes"
        rm -f "$PIDFILE" "$RECORDING_FILE"
        return
    fi
    
    log_message "Recording saved: ${FILE_SIZE_BYTES} bytes"
    
    # Show processing notification
    notify-send "⏳ Processing..." "Transcribing audio..." -i emblem-synchronizing -t 2000
    
    # Convert to MP3
    ffmpeg -i "$RECORDING_FILE" -ar 16000 -ac 1 -ab 32k "$COMPRESSED_FILE" -y > /dev/null 2>&1
    
    if [ ! -f "$COMPRESSED_FILE" ]; then
        log_message "WARNING: Compression failed, using WAV"
        COMPRESSED_FILE="$RECORDING_FILE"
    fi
    
    # Transcribe the audio
    if transcribe_with_gemini "$COMPRESSED_FILE" "$TRANSCRIPT_FILE"; then
        if [ -s "$TRANSCRIPT_FILE" ]; then
            # Get the transcribed text
            TRANSCRIBED_TEXT=$(cat "$TRANSCRIPT_FILE")
            
            # Get word count for notification
            WORD_COUNT=$(wc -w < "$TRANSCRIPT_FILE")
            
            # Restore focus to original window if available
            if [ -f /tmp/voice_active_window ]; then
                ORIGINAL_WINDOW=$(cat /tmp/voice_active_window)
                xdotool windowactivate $ORIGINAL_WINDOW 2>/dev/null
                sleep 0.1
            fi
            
            # Insert text at cursor position
            insert_text_at_cursor "$TRANSCRIBED_TEXT"
            
            # Show success notification
            notify-send "✅ Transcribed!" "Inserted $WORD_COUNT words (Also in clipboard)" -i emblem-default -t 3000
            
            log_message "Successfully inserted $WORD_COUNT words"
        else
            notify-send "❌ Error" "Transcription is empty!" -i dialog-error
            log_message "ERROR: Empty transcription"
        fi
    else
        notify-send "❌ Failed" "Could not transcribe audio" -i dialog-error
        log_message "ERROR: Transcription failed"
    fi
    
    # Clean up
    rm -f "$RECORDING_FILE" "$COMPRESSED_FILE" "$PIDFILE" /tmp/voice_active_window
    log_message "Cleanup complete"
}

# Function to show/edit last transcript
show_last_transcript() {
    if [ -f "$TRANSCRIPT_FILE" ]; then
        # Show in editable window
        EDITED_TEXT=$(zenity --text-info \
            --title="Last Transcript - Edit and press OK to insert" \
            --filename="$TRANSCRIPT_FILE" \
            --width=600 \
            --height=400 \
            --editable)
        
        if [ $? -eq 0 ] && [ ! -z "$EDITED_TEXT" ]; then
            # Insert the edited text
            insert_text_at_cursor "$EDITED_TEXT"
            notify-send "✅ Inserted" "Text inserted at cursor" -i emblem-default
        fi
    else
        notify-send "ℹ️ Info" "No transcript available" -i dialog-information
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
        # Paste from clipboard (backup method)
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
    chmod +x ~/voice_to_text.sh
    echo "✅ Voice to text script created"
}

# Create xbindkeys configuration
create_xbindkeys_config() {
    cat > ~/.xbindkeysrc << EOF
# Global hotkey configuration for voice to text

# Ctrl+Alt+S - Toggle voice recording and insert text
"$HOME/voice_to_text.sh toggle"
    control+alt + s

# Ctrl+Alt+V - Show/edit last transcript
"$HOME/voice_to_text.sh last"
    control+alt + v

# Ctrl+Alt+C - Copy last transcript to clipboard
"$HOME/voice_to_text.sh clipboard"
    control+alt + c

EOF
    echo "✅ Hotkey configuration created"
}

# Setup autostart
setup_autostart() {
    mkdir -p ~/.config/autostart
    
    cat > ~/.config/autostart/xbindkeys.desktop << EOF
[Desktop Entry]
Type=Application
Name=Voice to Text
Comment=Global hotkey daemon for voice to text insertion
Exec=xbindkeys
Hidden=false
NoDisplay=false
X-GNOME-Autostart-enabled=true
EOF
    echo "✅ Autostart configured"
}

# Test audio and typing
test_system() {
    echo "🎤 Testing audio system..."
    echo "----------------------------"
    
    # Check for audio devices
    echo "Audio input devices:"
    arecord -l | grep card || echo "  No devices found!"
    
    echo ""
    echo "Testing 3-second recording..."
    arecord -f S16_LE -r 16000 -c 1 -d 3 /tmp/test_audio.wav > /dev/null 2>&1
    
    if [ -f /tmp/test_audio.wav ]; then
        SIZE=$(du -h /tmp/test_audio.wav | cut -f1)
        echo "✅ Recording successful: $SIZE"
        rm /tmp/test_audio.wav
    else
        echo "❌ Recording failed!"
    fi
    
    # Test xdotool
    echo ""
    echo "Testing text insertion tools..."
    if command -v xdotool &> /dev/null; then
        echo "✅ xdotool is installed"
    else
        echo "❌ xdotool not found - text insertion won't work!"
    fi
    
    if command -v xclip &> /dev/null; then
        echo "✅ xclip is installed (clipboard support)"
    else
        echo "❌ xclip not found - clipboard support missing"
    fi
    
    # Test API
    source ~/.bashrc 2>/dev/null
    if [ ! -z "$GEMINI_API_KEY" ]; then
        echo ""
        echo "🔑 Testing Gemini API..."
        
        response=$(curl -s -X POST \
            -H "Content-Type: application/json" \
            -H "x-goog-api-key: $GEMINI_API_KEY" \
            -d '{
                "contents": [{
                    "parts": [{
                        "text": "Say hello"
                    }]
                }],
                "generationConfig": {
                    "temperature": 0.2,
                    "maxOutputTokens": 100
                }
            }' \
            "https://generativelanguage.googleapis.com/v1beta/models/gemini-1.5-flash-latest:generateContent" 2>/dev/null)
        
        if echo "$response" | grep -q "candidates"; then
            echo "✅ Gemini API is working"
        else
            echo "❌ API test failed"
        fi
    else
        echo "⚠️  No API key configured"
    fi
}

# Main setup function
setup() {
    clear
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "   🎤 Voice to Text - Direct Insertion"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo ""
    
    # Step 1: Check packages
    echo "Step 1: Checking required packages..."
    echo "--------------------------------------"
    local missing_packages=false
    
    for cmd in xbindkeys zenity arecord ffmpeg curl jq xdotool xclip; do
        if ! command -v $cmd &> /dev/null; then
            echo "  ❌ Missing: $cmd"
            missing_packages=true
        else
            echo "  ✅ Found: $cmd"
        fi
    done
    
    if [ "$missing_packages" = true ]; then
        echo ""
        read -p "Install missing packages? (y/n): " -n 1 -r
        echo
        if [[ $REPLY =~ ^[Yy]$ ]]; then
            install_packages
        fi
    fi
    
    # Step 2: Setup API key
    echo ""
    echo "Step 2: Gemini API Configuration"
    echo "---------------------------------"
    setup_api_key
    
    # Step 3: Create scripts
    echo ""
    echo "Step 3: Creating scripts..."
    echo "---------------------------"
    create_recording_script
    create_xbindkeys_config
    setup_autostart
    
    # Step 4: Test system
    echo ""
    echo "Step 4: Testing system..."
    echo "-------------------------"
    test_system
    
    # Step 5: Start services
    echo ""
    echo "Step 5: Starting services..."
    echo "-----------------------------"
    pkill xbindkeys 2>/dev/null
    sleep 1
    xbindkeys
    
    if pgrep xbindkeys > /dev/null; then
        echo "  ✅ xbindkeys started successfully"
    else
        echo "  ❌ Failed to start xbindkeys"
    fi
    
    # Final summary
    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "                    ✅ Setup Complete!"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo ""
    echo "🎯 How it works:"
    echo "  1. Place cursor where you want text"
    echo "  2. Press Ctrl+Alt+S to start recording"
    echo "  3. Speak your text"
    echo "  4. Press Ctrl+Alt+S to stop"
    echo "  5. Text will be typed at cursor position!"
    echo ""
    echo "📍 Hotkeys:"
    echo "  • Ctrl+Alt+S - Record and insert text"
    echo "  • Ctrl+Alt+V - View/edit last transcript"
    echo "  • Ctrl+Alt+C - Copy last to clipboard"
    echo ""
    echo "💡 Tips:"
    echo "  • Works in any application: terminal, vim, nano, VS Code, etc."
    echo "  • Text is also copied to clipboard as backup"
    echo "  • Speak clearly for best results"
    echo ""
    echo "Ready! Press Ctrl+Alt+S to start voice typing!"
    echo ""
}

# Test typing demonstration
demo_typing() {
    echo "This will demonstrate text insertion in 5 seconds..."
    echo "Click in any text field or editor where you want the text to appear."
    sleep 5
    xdotool type "This is a test of voice to text insertion!"
    echo "Text should have been typed at your cursor position."
}

# Command line options
case "$1" in
    "setup")
        setup
        ;;
    "test")
        test_system
        ;;
    "demo")
        demo_typing
        ;;
    "update-key")
        sed -i '/GEMINI_API_KEY/d' ~/.bashrc 2>/dev/null
        [ -f ~/.zshrc ] && sed -i '/GEMINI_API_KEY/d' ~/.zshrc 2>/dev/null
        setup_api_key
        echo "✅ API key updated. Please run: source ~/.bashrc"
        ;;
    "logs")
        if [ -f /tmp/voice_recorder.log ]; then
            tail -50 /tmp/voice_recorder.log
        else
            echo "No logs found"
        fi
        ;;
    *)
        echo "Voice to Text - Direct Insertion"
        echo ""
        echo "Usage: $0 {setup|test|demo|update-key|logs}"
        echo ""
        echo "  setup      - Complete installation"
        echo "  test       - Test audio and API"
        echo "  demo       - Demo text insertion"
        echo "  update-key - Change API key"
        echo "  logs       - View recent logs"
        echo ""
        echo "Quick start: $0 setup"
        ;;
esac
