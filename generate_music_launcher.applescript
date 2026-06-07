on run argv
    set parsedTitle to item 1 of argv
    set startTimestamp to item 2 of argv

    tell application "System Events" to set isRunning to (name of processes) contains "Music"

    tell application "Music"
        -- Warm up Music.app completely hidden if it was closed
        if not isRunning then
            do shell script "open -j -a Music"
            -- We no longer manually delay here. The next Apple Event will natively block until Music is ready.
        end if
    end tell

    tell application "Music"
        -- Check if we need to enter full stealth mode
        -- We only need to hide the process if the Main Window is visible (to hide it) 
        -- OR if no windows are visible (because `play` natively forces the Main Window open)
        set needsStealth to false
        try
            if (exists window "Music") and (visible of window "Music" is true) then
                set needsStealth to true
            else if not ((exists window "MiniPlayer") and (visible of window "MiniPlayer" is true)) then
                set needsStealth to true
            end if
        on error
            -- Default to stealth if window states are unreadable
            set needsStealth to true
        end try
    end tell

    if needsStealth then
        -- IMMEDIATELY hide the app so the main window is forced invisible
        tell application "System Events"
            try
                set visible of process "Music" to false
            end try
        end tell
    end if

    tell application "Music"
        if not isRunning then
            -- Safely wait for the library to populate in the background (max 3 seconds: 30 * 0.1s)
            set maxLibraryRetries to 30
            repeat until (count of tracks of library playlist 1) > 0 or maxLibraryRetries = 0
                delay 0.1
                set maxLibraryRetries to maxLibraryRetries - 1
            end repeat
        end if
        
        -- Play from start to finish
        set shuffle enabled to false
        set song repeat to off
        
        set forceReset to "false"
        try
            set forceReset to item 3 of argv
        end try

        set playbackStarted to false
        
        -- WARM EXECUTION OPTIMIZATION: Check if the requested album is ALREADY the current track!
        -- If we call `play playlist`, Apple Music natively restarts the queue, which forces an artwork crossfade flicker.
        -- By just calling `play`, we smoothly resume the current track with absolutely ZERO native UI redraw!
        -- Unless the user explicitly requested a --reset!
        if forceReset is not "true" then
            try
                if (album of current track is parsedTitle) or (album of current track contains parsedTitle) then
                    if player state is not playing then
                        play
                    end if
                    set playbackStarted to true
                end if
            end try
        end if
        
        -- Try playing as an exact playlist first
        if not playbackStarted then
            try
                play playlist parsedTitle
                set playbackStarted to true
            on error
                -- CACHE OPTIMIZATION: If the stealth playlist exists from a previous run, check if it matches!
                -- Because sequential hotkeys are intercepted by the Warm Execution block above, 
                -- this is only evaluated on cold track switches, so the IPC overhead is negligible.
                set queueNeeded to true
                try
                    if exists playlist "TempStealthPlaylist" then
                        if (album of track 1 of playlist "TempStealthPlaylist" is parsedTitle) or (album of track 1 of playlist "TempStealthPlaylist" contains parsedTitle) then
                            set queueNeeded to false
                            play playlist "TempStealthPlaylist"
                            set playbackStarted to true
                        else
                            delete playlist "TempStealthPlaylist"
                        end if
                    end if
                end try
                
                if not playbackStarted then
                    try
                        if queueNeeded then
                            set tempPl to make new user playlist with properties {name:"TempStealthPlaylist"}
                            try
                                duplicate (every track whose album is parsedTitle) to tempPl
                            on error
                                duplicate (every track whose album contains parsedTitle) to tempPl
                            end try
                        else
                            set tempPl to playlist "TempStealthPlaylist"
                        end if
                        
                        if (count of tracks of tempPl) > 0 then
                            play tempPl
                            set playbackStarted to true
                        end if
                    end try
                end if
            end try
        end if
        
        if not playbackStarted then
            -- Make sure to unhide before showing the alert
            tell application "System Events"
                try
                    set visible of process "Music" to true
                end try
            end tell
            tell me to display alert "Music Failed to Play" message ¬
                "The parsed Apple Music title ('" & parsedTitle & "') could not be played." & linefeed & linefeed & ¬
                "Please ensure this exact album/playlist is saved to your local Apple Music Library." as warning
            return "ERROR: Music failed to play."
        end if
        
        -- ====================================================================================
        -- EVENT-DRIVEN UI OPTIMIZATION
        -- We spawn the MiniPlayer IMMEDIATELY after calling play, but BEFORE waiting for the stream.
        -- This allows the Apple Music GPU thread to decode and paint the artwork into the hidden
        -- window buffer *concurrently* while the network thread buffers the internet stream!
        -- ====================================================================================
        set miniPlayerOpen to false
        try
            if (exists window "MiniPlayer") and (visible of window "MiniPlayer" is true) then
                set miniPlayerOpen to true
            end if
        end try
        
        if not miniPlayerOpen then
            tell application "System Events"
                tell process "Music"
                    try
                        if exists menu item "MiniPlayer" of menu "Window" of menu bar 1 then
                            click menu item "MiniPlayer" of menu "Window" of menu bar 1
                        else if exists menu item "Switch to MiniPlayer" of menu "Window" of menu bar 1 then
                            click menu item "Switch to MiniPlayer" of menu "Window" of menu bar 1
                        end if
                    end try
                end tell
            end tell
        end if

        -- Wait up to 10 seconds for the internet stream to actually start playing.
        -- While we wait for this, the artwork is rendering invisibly!
        set maxStreamBufferWait to 100
        repeat until player state is playing or maxStreamBufferWait = 0
            delay 0.1
            set maxStreamBufferWait to maxStreamBufferWait - 1
        end repeat
        
        -- A tiny 0.3s safety net to guarantee the GPU flips the final rendered frame.
        -- Because the artwork painted concurrently with the stream buffer, we don't need a massive delay anymore.
        delay 0.3
        

        -- Destroy EVERY window safely EXCEPT the MiniPlayer to prevent random flashes
        try
            set windowList to every window
            repeat with w in windowList
                if name of w is not "MiniPlayer" then
                    close w
                end if
            end repeat
        end try
        
        -- Only unhide if we explicitly hid it earlier, preventing OS-level redraw flickers on warm boots
        if needsStealth then
            tell application "System Events"
                try
                    set visible of process "Music" to true
                end try
            end tell
        end if
        
        activate

        -- Seek to timestamp if provided
        if startTimestamp is not "" then
            set player position to (startTimestamp as real)
        end if

        return "SUCCESS: Parsed '" & parsedTitle & "' and it successfully started playing in stealth mode!"
    end tell
end run