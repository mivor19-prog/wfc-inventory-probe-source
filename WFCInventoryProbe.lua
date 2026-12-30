-- WFC-P0-INV-001-R2: one manually selected ordinary bag, two matching reads.
-- No frames, events, timers, persistence, action execution, or external transfers.
local KEY, ALIAS = "WFCINVPROBE", "/wfcscan"
local MAX_INT, MAX_SLOTS = 2147483647, 40
local UNKNOWN = "UNKNOWN"

-- These predicates are consulted only to reject values, never to recover them.
local function public(value)
    if type(issecretvalue) ~= "function" then return false end
    local ok, secret = pcall(issecretvalue, value)
    return ok and type(secret) == "boolean" and secret == false
end
local function publicTable(value)
    if not public(value) or type(value) ~= "table" or type(issecrettable) ~= "function" then return false end
    local ok, secret = pcall(issecrettable, value)
    return ok and type(secret) == "boolean" and secret == false
end
local function isInt(v, lo, hi)
    return type(v) == "number" and v >= lo and v <= hi and v == math.floor(v)
end

local function runInternal(input)
    local failure
    local function fail(reason)
        failure = reason
        error("WFC stopped", 0)
    end
    local function guard(v)
        if not public(v) then fail("GUARD") end
        return v
    end
    local function member(t, k)
        if not publicTable(t) then fail("GUARD") end
        local ok, v = pcall(function() return t[k] end)
        if not ok then fail("API") end
        return guard(v)
    end
    local function requireFunction(f)
        if type(guard(f)) ~= "function" then fail("API") end
        return f
    end
    local function call(f, ...)
        local ok, a, b, c, d = pcall(f, ...)
        if not ok then fail("API") end
        return a, b, c, d
    end
    local function integer(v, lo, hi)
        if not isInt(guard(v), lo, hi) then fail("DATA") end
        return v
    end
    local function metadataName(v)
        guard(v)
        if type(v) ~= "string" or #v == 0 or #v > 80 or v:find("[^ -~]") or v:find("|",1,true) then return UNKNOWN,false end
        return v,true
    end
    local function snapshot()
        guard(input)
        if type(input) ~= "string" or (input ~= "" and not input:match("^[0-4]$")) then
            return {"WFC usage: /wfcscan [0-4]"}
        end
        local bag = input == "" and 0 or tonumber(input)
        if type(issecrettable) ~= "function" then fail("GUARD") end
        local version, build, _, iface = call(requireFunction(GetBuildInfo))
        if guard(version) ~= "1.60.1" or guard(build) ~= "71619" or guard(iface) ~= 16001
            or guard(WOW_PROJECT_ID) ~= 18 or guard(_VERSION) ~= "Lua 5.1"
            or guard(call(requireFunction(GetLocale))) ~= "enUS" then fail("IDENTITY") end
        local bagIndex = member(Enum, "BagIndex")
        local enumKey = bag == 0 and "Backpack" or "Bag_" .. bag
        if member(bagIndex, enumKey) ~= bag then fail("IDENTITY") end
        local combat = requireFunction(member(C_RestrictedActions, "InCombatLockdown"))
        local function context()
            local value = guard(call(combat))
            if type(value) ~= "boolean" or value ~= false then fail("CONTEXT") end
        end
        context()
        local capacity = requireFunction(member(C_Container,"GetContainerNumSlots"))
        local freeSlots = requireFunction(member(C_Container,"GetContainerNumFreeSlots"))
        local itemID = requireFunction(member(C_Container,"GetContainerItemID"))
        local itemInfo = requireFunction(member(C_Container,"GetContainerItemInfo"))
        local itemName = requireFunction(member(C_Item,"GetItemNameByID"))
        local itemMeta = requireFunction(member(C_Item,"GetItemInfo"))
        local function counts()
            local cap = integer(call(capacity,bag), bag == 0 and 1 or 0, MAX_SLOTS)
            local free, family = call(freeSlots,bag)
            integer(free,0,cap)
            guard(family)
            if family ~= nil then integer(family,0,MAX_INT) end
            return cap, free, family
        end
        local function readSlot(slot)
            local id = guard(call(itemID,bag,slot))
            local info = guard(call(itemInfo,bag,slot))
            if id == nil and info == nil then return nil,nil end
            integer(id,1,MAX_INT)
            if not publicTable(info) then fail("GUARD") end
            local qty = integer(member(info,"stackCount"),1,MAX_INT)
            return id,qty
        end
        local cap,free,family = counts()
        local empty, rows = 0, {}
        local partial = family == nil
        local lines = {"WFC INV-001 bag="..bag.." capacity="..cap.." free="..free.." family="..(family == nil and UNKNOWN or tostring(family))}
        for slot=1,cap do
            local id,qty = readSlot(slot)
            rows[slot] = {id=id,qty=qty}
            if id == nil then
                empty = empty+1
                lines[#lines+1] = "slot="..slot.." EMPTY"
            else
                local name, nameValid = metadataName(call(itemName,id))
                -- The eleventh data return only; other returns intentionally discarded.
                local ok, _, _, _, _, _, _, _, _, _, _, price = pcall(itemMeta,id)
                if not ok then fail("API") end
                guard(price)
                local priceText = isInt(price,0,MAX_INT) and tostring(price) or UNKNOWN
                if not nameValid or priceText == UNKNOWN then partial = true end
                lines[#lines+1] = "slot="..slot.." id="..id.." qty="..qty.." name="..name.." unitCopper="..priceText
            end
        end
        if empty ~= free then fail("DATA") end
        context()
        local cap2,free2,family2 = counts()
        if cap2 ~= cap or free2 ~= free or family2 ~= family then fail("CHANGED") end
        for slot=1,cap do
            local id,qty = readSlot(slot)
            if id ~= rows[slot].id or qty ~= rows[slot].qty then fail("CHANGED") end
        end
        context()
        lines[#lines+1] = partial and "WFC PARTIAL_METADATA" or "WFC COMPLETE_SAMPLE"
        if #lines > MAX_SLOTS+2 then fail("INTERNAL") end
        for i=1,#lines do if #lines[i] > 160 then fail("INTERNAL") end end
        return lines
    end
    local ok, lines = pcall(snapshot)
    if not ok then
        print("WFC ABORT "..(failure or "INTERNAL"))
        return
    end
    for i=1,#lines do print(lines[i]) end
end

-- All manual execution, including local output, is contained. A sink error
-- invalidates any prefix already printed: no retries or fallback output.
local function run(input)
    pcall(runInternal, input)
end

-- Quiet registration: inspect only slash alias globals, preserve existing commands.
-- This is a local, bounded collision check, not a global data inventory.
local function register()
    if not publicTable(_G) or not publicTable(SlashCmdList) then return end
    local existing = SlashCmdList[KEY]
    if not public(existing) or existing ~= nil then return end
    local n=0
    for k in pairs(_G) do
        n=n+1
        if n>200000 or not public(k) then return end
        if type(k)=="string" and k:match("^SLASH_.*%d+$") then
            local v=_G[k]
            if not public(v) then return end
            if k:match("^SLASH_WFCINVPROBE%d+$") or (type(v)=="string" and v:lower()==ALIAS) then return end
        end
    end
    SLASH_WFCINVPROBE1 = ALIAS
    SlashCmdList[KEY] = run
end
pcall(register)
