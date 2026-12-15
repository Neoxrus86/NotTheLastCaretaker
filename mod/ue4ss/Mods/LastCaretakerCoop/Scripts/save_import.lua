-- Compression-independent guest import. Only native game functions decode saves.
local D = require('coop_diag')
local M = {}
local PENDING = 'coop_import.txt'

local function read(path)
    local f, _, code = io.open(path, 'rb')
    if not f then return nil, code end
    local data = f:read('*a'); f:close(); return data
end
local function exists(path, strict)
    local f, _, code = io.open(path, 'rb')
    if not f then return strict and code ~= 2 or false end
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

-- Select by the unique staged file, never by an empty destination or a
-- directory name. Only non-ASCII characters may have another byte spelling.
local function selectPath(path, hex, suffix)
    local rest = path:match('^[A-Za-z]:/(.+)$')
    assert(rest and not rest:find('[%z\1-\31:*?"<>|\\]') and not rest:find('..', 1, true)
        and not rest:find('//', 1, true) and not ('/'..rest..'/'):find('[. ]/'), 'invalid local path')
    local alt
    if hex then
        assert(#hex <= 65534 and #hex % 2 == 0 and hex:match('^[0-9a-f]+$'), 'invalid ANSI path')
        alt = hex:gsub('..', function(pair) return string.char(tonumber(pair, 16)) end)
        local n = 0
        for _, c in utf8.codes(path) do
            n = n + 1
            local b = alt:byte(n)
            assert(b and (c < 128 and b == c or c >= 128 and b >= 128), 'inconsistent ANSI path')
        end
        assert(n == #alt and alt ~= path, 'invalid ANSI path length')
    end
    local function probe(name)
        local f = io.open(name..suffix, 'rb')
        if not f then return false end
        local byte = f:read(1)
        f:close()
        assert(byte and #byte > 0, 'unreadable local file')
        return true
    end
    local primary, secondary = probe(path), alt and probe(alt) or false
    assert(primary ~= secondary, 'missing or ambiguous local file')
    return primary and path or alt, alt and (primary and 'utf8' or 'ansi')
end

-- Compare against the native file at the next join, even when someone
-- later uses the same slot for a personal world. A stale or missing
-- receipt only costs a free slot. It must never grant permission by name.
local function receipt(pending, transfer, slot, native)
    if not native or native.slot ~= slot or type(native.save) ~= 'string'
        or #native.save ~= 32 or not native.save:match('^[0-9a-f]+$') then return end
    local path, n = pending:gsub('coop_import%.txt$', 'coop_native_receipt.txt')
    if n ~= 1 then return end
    local temp = path .. '.' .. transfer .. '.tmp'
    if exists(temp) then return end
    local body = slot .. '\n' .. native.save .. '\n'
    local f = io.open(temp, 'wb')
    if not f then return end
    local written = f:write(body)
    local closed = f:close()
    if not written or not closed or read(temp) ~= body then return end
    if exists(path) and not os.remove(path) then return end
    return os.rename(temp, path)
end

function M.complete(slot, gs, pendingFile, identify, role, expected)
    pendingFile = pendingFile or PENDING
    local raw, code = read(pendingFile)
    -- No names, transfer keys, save hashes or error details enter the diagnostic stream.
    local stage, publishedState, receiptState = 0, 0, 0
    local function report(ok)
        D.event('save', 'import_end', ok and 1 or 0, stage, publishedState, receiptState,
            role == 'C' and 1 or role == 'H' and 2 or 0, expected and 1 or 0)
    end
    if role == 'C' and not raw then report(false); return false, 'guest import record missing or unreadable' end
    if role == 'H' and raw then report(false); return false, 'unresolved guest import on host' end
    if expected and role == 'H' and code ~= 2 then report(false); return false, 'cannot rule out pending guest import' end
    if not raw then return true end
    D.event('save', 'import_begin', expected and 1 or 0)
    local ticket, verified
    local good, result = pcall(function()
        stage = 1
        local p = fields(raw)
        assert(p.version == '1', 'unsupported import record')
        assert(p.slot == slot, 'pending import belongs to another slot')
        local id, other, digit = slot:match('^(%d+)/(%d+)_(%d)$')
        assert(id and #id == 17 and other == id and digit, 'invalid local slot')
        assert(p.transfer and #p.transfer == 32 and p.transfer:match('^[0-9a-f]+$'), 'invalid transfer identity')
        if expected then
            assert(role == 'C' and p.transfer == expected.transfer, 'different bridge transfer')
            assert(p.receipt == '1', 'missing native receipt requirement')
        end
        assert(p.source == id .. '/coop_incoming_' .. p.transfer, 'invalid import source')
        assert(p.root and p.root:match('^%a:/') and not p.root:find('..', 1, true), 'invalid save root')
        assert(p.backup ~= nil, 'missing backup field')
        stage = 2
        local root, mode = selectPath(p.root:gsub('/+$', ''), p.rootansi, '/'..p.source..'.sav')
        root = root .. '/'
        if p.rootansi or p.backupansi then
            assert(p.receipt == '1' and (p.backup ~= '' or not p.backupansi), 'invalid path metadata')
            if p.backup ~= '' then
                local tail = '/coop_backups/'..p.transfer..'_slot'..digit..'.sav'
                assert(p.backup:sub(-#tail) == tail, 'backup belongs to another transfer')
                local backup, other = selectPath(p.backup, p.backupansi, '')
                assert(not mode or not other or mode == other, 'inconsistent path encodings')
                p.backup = backup
            end
        end
        local sourceFile = root .. p.source .. '.sav'
        local targetFile = root .. slot .. '.sav'
        local temporary = id .. '/coop_native_' .. p.transfer
        local temporaryFile = root .. temporary .. '.sav'
        local rollback = root .. id .. '/coop_rollback_' .. p.transfer .. '.sav'
        stage = 3
        assert(not exists(temporaryFile, expected) and not exists(rollback, expected),
            'previous import attempt needs inspection')
        assert(gs:DoesSaveGameExist(p.source, 0), 'received save is missing')
        -- A cloud client can replace the source during the native read.
        -- Check both sides of that read before touching any guest slot.
        stage = 4
        if expected then
            ticket = identify(sourceFile, slot)
            assert(ticket and ticket.slot == slot and ticket.save == expected.image,
                'received image differs from bridge transfer')
        end
        stage = 5
        local sg = gs:LoadGameFromSlot(p.source, 0)
        assert(valid(sg), 'game could not decode the received save')
        if expected then
            local current = identify(sourceFile, slot)
            assert(current and current.slot == slot and current.save == expected.image,
                'received image changed during native read')
        end
        stage = 6
        sg:SetSlotName(slot)
        assert(text(sg:GetSlotName()) == slot, 'native slot rename failed')
        if expected and expected.beforeCommit then
            assert(expected.beforeCommit(false), 'startup confirmation lost before native staging')
        end
        -- Serialize to a new file first; never write over a real slot during validation.
        stage = 7
        assert(gs:SaveGameToSlot(sg, temporary, 0), 'native save failed')
        local check = gs:LoadGameFromSlot(temporary, 0)
        assert(valid(check) and text(check:GetSlotName()) == slot, 'native save read-back failed')
        assert(exists(temporaryFile), 'native save was written to an unexpected folder')
        local native
        stage = 8
        if p.receipt == '1' and identify then
            local known, value = pcall(identify, temporaryFile, slot)
            if known then native = value end
        end
        if expected then
            assert(native and native.slot == slot and type(native.save) == 'string' and #native.save == 32
                and native.save:match('^[0-9a-f]+$'), 'cannot verify native guest image')
        end
        stage = 9
        if p.backup == '' then
            assert(not exists(targetFile, expected), 'target slot appeared after receiving the save')
        else
            local backup = read(p.backup)
            assert(backup and read(targetFile) == backup, 'target slot changed after receiving the save')
        end
        if expected then assert(read(pendingFile) == raw, 'import record changed while staging') end
        if expected and expected.beforeCommit then
            assert(expected.beforeCommit(true), 'startup confirmation lost before slot replacement')
        end
        stage = 10
        local movedOld = false
        if p.backup ~= '' then
            assert(os.rename(targetFile, rollback), 'could not preserve the previous guest save')
            publishedState = 5
            local saved = read(rollback)
            if not saved or saved ~= read(p.backup) then
                assert(os.rename(rollback, targetFile), 'target changed, recover previous save from ' .. rollback)
                publishedState = 4
                error('target changed during publication')
            end
            movedOld = true
        end
        stage = 11
        local moved, why = os.rename(temporaryFile, targetFile)
        if not moved then
            if movedOld then
                local restored = os.rename(rollback, targetFile)
                assert(restored, 'publish and rollback failed; recover previous save from ' .. rollback)
                publishedState = 4
            end
            error('could not publish imported save: ' .. tostring(why))
        end
        -- Confirm the exact published file, not just the temporary native output.
        publishedState = 1
        stage = 12
        local published = gs:LoadGameFromSlot(slot, 0)
        local function sameImage(file)
            local ok, value = pcall(identify, file, slot)
            return ok and value and value.slot == slot and native.slot == slot and value.save == native.save
        end
        if not valid(published) or text(published:GetSlotName()) ~= slot then
            -- Another writer may have replaced the slot since publication.
            -- Preserve the actual file before considering a rollback.
            assert(os.rename(targetFile, temporaryFile), 'failed read-back, could not preserve published slot')
            if native and not sameImage(temporaryFile) then
            publishedState = 2
                assert(os.rename(temporaryFile, targetFile), 'changed slot retained in ' .. temporaryFile)
                publishedState = 3
                error('failed read-back, changed slot preserved')
            end
            if movedOld then assert(os.rename(rollback, targetFile), 'read-back failed; restore from ' .. rollback) end
            if movedOld then publishedState = 4 end
            if native then os.remove(temporaryFile) end
            error('published guest save failed read-back')
        end
        stage = 13
        if native then assert(sameImage(targetFile), 'published guest save changed during import') end
        if expected then verified = published end
        -- Keep both copies through the entire commit. On an interrupted
        -- publish the old slot is still recoverable by its transfer name.
        if movedOld then
            local prior = read(rollback)
            assert(prior and prior == read(p.backup), 'previous backup changed, preserved rollback')
        end
        stage = 14
        -- Bind a private guest profile to the received image, before the
        -- native slot rename can change any of its serialized bytes.
        if identify and not ticket then
            local known, value = pcall(identify, sourceFile, slot)
            if known then ticket = value end
        end
        if expected then assert(read(pendingFile) == raw, 'import record changed during publication') end
        assert(os.remove(pendingFile), 'import complete, but pending record could not be removed')
        if native then
            local called, wrote = pcall(receipt, pendingFile, p.transfer, slot, native)
            receiptState = not called and 3 or wrote and 1 or 2
        end
        stage = 15
        os.remove(sourceFile)
        if movedOld then os.remove(rollback) end
        return true
    end)
    report(good and result)
    if not good then return false, tostring(result) end
    if expected then return result, nil, ticket, verified end
    return result, nil, ticket
end

return M
