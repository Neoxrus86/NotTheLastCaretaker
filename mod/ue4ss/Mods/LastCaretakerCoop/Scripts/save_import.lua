-- Compression-independent guest import. Only native game functions decode saves.
local M = {}
local PENDING = 'coop_import.txt'

local function read(path)
    local f = io.open(path, 'rb')
    if not f then return nil end
    local data = f:read('*a'); f:close(); return data
end
local function exists(path)
    local f = io.open(path, 'rb')
    if not f then return false end
    f:close(); return true
end
local function valid(o) return o and o.IsValid and o:IsValid() end
local function text(s) return type(s) == 'string' and s or s:ToString() end
local function fields(raw)
    local out = {}
    for line in raw:gmatch('[^\r\n]+') do
        local k, v = line:match('^([a-z]+)=(.*)$')
        if not k or out[k] ~= nil then error('invalid import record') end
        out[k] = v
    end
    return out
end

function M.complete(slot, gs, pendingFile, identify)
    pendingFile = pendingFile or PENDING
    local raw = read(pendingFile)
    if not raw then return true end
    local ticket
    local good, result = pcall(function()
        local p = fields(raw)
        assert(p.version == '1', 'unsupported import record')
        assert(p.slot == slot, 'pending import belongs to another slot')
        local id, other, digit = slot:match('^(%d+)/(%d+)_(%d)$')
        assert(id and #id == 17 and other == id and digit, 'invalid local slot')
        assert(p.transfer and #p.transfer == 32 and p.transfer:match('^[0-9a-f]+$'), 'invalid transfer identity')
        assert(p.source == id .. '/coop_incoming_' .. p.transfer, 'invalid import source')
        assert(p.root and p.root:match('^%a:/') and not p.root:find('..', 1, true), 'invalid save root')
        assert(p.backup ~= nil, 'missing backup field')
        local root = p.root:gsub('/+$', '') .. '/'
        local sourceFile = root .. p.source .. '.sav'
        local targetFile = root .. slot .. '.sav'
        local temporary = id .. '/coop_native_' .. p.transfer
        local temporaryFile = root .. temporary .. '.sav'
        local rollback = root .. id .. '/coop_rollback_' .. p.transfer .. '.sav'
        assert(not exists(temporaryFile) and not exists(rollback), 'previous import attempt needs inspection')
        assert(gs:DoesSaveGameExist(p.source, 0), 'received save is missing')
        local sg = gs:LoadGameFromSlot(p.source, 0)
        assert(valid(sg), 'game could not decode the received save')
        sg:SetSlotName(slot)
        assert(text(sg:GetSlotName()) == slot, 'native slot rename failed')
        -- Serialize to a new file first; never write over a real slot during validation.
        assert(gs:SaveGameToSlot(sg, temporary, 0), 'native save failed')
        local check = gs:LoadGameFromSlot(temporary, 0)
        assert(valid(check) and text(check:GetSlotName()) == slot, 'native save read-back failed')
        assert(exists(temporaryFile), 'native save was written to an unexpected folder')
        if p.backup == '' then
            assert(not exists(targetFile), 'target slot appeared after receiving the save')
        else
            local backup = read(p.backup)
            assert(backup and read(targetFile) == backup, 'target slot changed after receiving the save')
        end
        local movedOld = false
        if exists(targetFile) then
            assert(os.rename(targetFile, rollback), 'could not preserve the previous guest save')
            movedOld = true
        end
        local moved, why = os.rename(temporaryFile, targetFile)
        if not moved then
            if movedOld then
                local restored = os.rename(rollback, targetFile)
                assert(restored, 'publish and rollback failed; recover previous save from ' .. rollback)
            end
            error('could not publish imported save: ' .. tostring(why))
        end
        -- Confirm the exact published file, not just the temporary native output.
        local published = gs:LoadGameFromSlot(slot, 0)
        if not valid(published) or text(published:GetSlotName()) ~= slot then
            os.remove(targetFile)
            if movedOld then assert(os.rename(rollback, targetFile), 'read-back failed; restore from ' .. rollback) end
            error('published guest save failed read-back')
        end
        -- A previous owned save also remains in the bridge's permanent backup directory.
        if movedOld then os.remove(rollback) end
        -- Bind a private guest profile to the received image, before the
        -- native slot rename can change any of its serialized bytes.
        if identify then
            local known, value = pcall(identify, sourceFile, slot)
            if known then ticket = value end
        end
        os.remove(sourceFile)
        assert(os.remove(pendingFile), 'import complete, but pending record could not be removed')
        return true
    end)
    if not good then return false, tostring(result) end
    return result, nil, ticket
end

return M
