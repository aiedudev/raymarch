-- Uninstall only named packages and keep the package details from brew's final status.
return {
    arguments = function(args)
        if #args == 0 then return {} end
        local out = {"uninstall"}
        for _, arg in ipairs(args) do out[#out+1] = arg end
        return out
    end,
    completion = function(job)
        if job.last:match("^Removed") or job.last:match("^Installed") or job.last:find("already installed", 1, true) then
            return job.last
        end
        return "Uninstalled " .. table.concat(job.args, " ")
    end,
}
