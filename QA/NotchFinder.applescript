on run arguments
    if (count arguments) < 2 then error "Usage: open|check|close FIXTURE_FOLDER ..."
    set operation to item 1 of arguments
    set fixturePath to item 2 of arguments
    set fixtureFolder to POSIX file fixturePath as alias
    set fixtureName to name of (info for fixtureFolder)
    if fixtureName does not start with "dynamic-continent-notch-qa." then error "Use a dedicated notch QA fixture folder."

    if operation is "close" then
        set fixtureWindowID to (item 3 of arguments) as integer
        tell application id "com.apple.finder"
            if exists Finder window id fixtureWindowID then
                set fixtureWindow to Finder window id fixtureWindowID
                if (target of fixtureWindow as alias) = fixtureFolder then close fixtureWindow
            end if
        end tell
        return 0
    end if

    if operation is not "open" and operation is not "check" then error "Unknown Finder QA operation."
    if (count arguments) < 3 then error "Supply at least one synthetic filename."

    set expectedFiles to {}
    repeat with fixtureFile in items 3 thru -1 of arguments
        set fixtureFileName to contents of fixtureFile
        if fixtureFileName contains "/" or fixtureFileName contains ":" then error "Expected a basename."
        if fixtureFileName is not in {"01-anchor.txt", "02-payload.png", "sample.txt", "pixel.png"} then error "Expected a supported fixture filename."
        set end of expectedFiles to POSIX file (fixturePath & "/" & fixtureFileName) as alias
    end repeat

    tell application id "com.apple.finder"
        set createdWindowID to missing value
        if operation is "open" then
            activate
            set fixtureWindow to make new Finder window to fixtureFolder
            set createdWindowID to id of fixtureWindow
        end if
        try
            if operation is "open" then
                set target of Finder window id createdWindowID to fixtureFolder
                set current view of Finder window id createdWindowID to list view
                set bounds of Finder window id createdWindowID to {320, 190, 1060, 680}
                set index of Finder window id createdWindowID to 1
                delay 0.3
                select expectedFiles
                delay 0.22
            end if
            if (target of Finder window 1 as alias) is not fixtureFolder then error "Fixture folder is not the front Finder window."
            set observedFiles to selection as alias list
            if (count observedFiles) is not (count expectedFiles) then error "Unexpected Finder selection size."
            repeat with selectedFile in expectedFiles
                if contents of selectedFile is not in observedFiles then error "Unexpected Finder selection."
            end repeat
            if operation is "open" then return createdWindowID
            return count observedFiles
        on error problem number errorNumber
            if createdWindowID is not missing value then
                try
                    close Finder window id createdWindowID
                end try
            end if
            error problem number errorNumber
        end try
    end tell
end run
