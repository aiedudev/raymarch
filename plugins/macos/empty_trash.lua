-- Finder empties the Trash on all mounted disks.
return { run = function() return { appleScript = 'tell application "Finder" to empty trash' } end }
