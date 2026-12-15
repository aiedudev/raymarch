-- Upgrade the specified packages or everything, summarizing the entire job.
return {
    arguments = function(args)
        local out = {"upgrade"}
        for _, arg in ipairs(args) do out[#out+1] = arg end
        return out
    end,
    completion = function(job)
        return "Upgraded " .. (#job.args == 0 and "everything" or table.concat(job.args, " "))
    end,
}
