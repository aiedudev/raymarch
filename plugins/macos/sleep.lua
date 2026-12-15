-- Wait for key-up before requesting sleep, so the shortcut cannot wake the Mac.
return { run = function()
    return { event = "slep", releaseTimeout = 10, settleMilliseconds = 150 }
end }
