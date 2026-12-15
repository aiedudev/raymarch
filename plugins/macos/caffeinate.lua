-- Toggle the native power assertion. Describe the active state in both menus.
return {
    run = function(active) return { awake = not active } end,
    active = function()
        return {
            title = "macos:decaffeinate", symbol = "cup.and.heat.waves.fill",
            menuSymbol = "cup.and.saucer.fill", tooltip = "Mac stays awake. Click to stop."
        }
    end
}
