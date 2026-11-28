local CACHE_SECONDS, TIMEOUT, SEND_INTERVAL = 10, 5, 0.75
local frame = CreateFrame("Frame")
local tip = CreateFrame("GameTooltip", "MultiBotQuestProgressTooltip", UIParent, "GameTooltipTemplate")
local party, quests, bags = {}, {}, {}
local selected
local panelDismissed = false
local hovered, pending, questTime, nextSend, sequence = nil, nil, nil, 0, 0
local pool, db
local questUnavailable = false
local hooked = setmetatable({}, {__mode = "k"})
local tick

local function partyMembers()
    local members = {}
    local raid = GetNumRaidMembers()
    local prefix = raid > 0 and "raid" or "party"
    for i = 1, (raid > 0 and raid or GetNumPartyMembers()) do
        local unit = prefix .. i
        local name = UnitName(unit)
        if name and not UnitIsUnit(unit, "player") and UnitIsConnected(unit) then
            local _, class = UnitClass(unit)
            members[name] = class or true
        end
    end
    return members
end

local function questItems(id, index)
    local items, ids = {}, {}
    if db and db.QueryQuestSingle then
        local objectives = db.QueryQuestSingle(id, "objectives")
        for _, objective in ipairs(objectives and objectives[3] or {}) do
            local item = tonumber(objective[1])
            if item and item > 0 then ids[#ids + 1] = item end
        end
    end
    if not index then return items end
    for i = 1, GetNumQuestLeaderBoards(index) or 0 do
        local text, kind = GetQuestLogLeaderBoard(i, index)
        if kind == "item" and text then
            local name, required = text:match("^(.-):%s*%d+%s*/%s*(%d+)")
            if name and tonumber(required) > 0 then
                items[#items + 1] = {name = name, required = tonumber(required)}
            end
        end
    end
    if #ids == #items then
        for i, item in ipairs(items) do
            local known = GetItemInfo(ids[i])
            if not known or known == item.name then item.id = ids[i] end
        end
    end
    return items
end

local function questAt(index)
    if not index or index <= 0 then return end
    local title, _, _, _, _, _, _, eighth, ninth = GetQuestLogTitle(index)
    local link = GetQuestLink(index)
    local id = link and tonumber(link:match("quest:(%d+)")) or tonumber(ninth) or tonumber(eighth)
    if title and id and id > 0 then return id, title, index end
end

local function trackerQuest(line)
    if line.mode ~= "quest" and line.mode ~= "objective" then return end
    local id = line.Quest and tonumber(line.Quest.Id)
    if not id or id <= 0 then return end
    if QuestieCompat and QuestieCompat.GetQuestLogIndexByID then
        local index = QuestieCompat.GetQuestLogIndexByID(id)
        if index and index > 0 then return id, (GetQuestLogTitle(index)), index end
    end
    for index = 1, GetNumQuestLogEntries() do
        local logId, title = questAt(index)
        if logId == id then return id, title, index end
    end
    return id
end

local panel, scroll, page
local labels = {}
local function createPanel()
    if panel or not QuestLogFrame then return end
    -- Keep the anchor on the log without exposing our footer to Quest Log skin scans.
    panel = CreateFrame("Frame", "MultiBotQuestProgressPanel", UIParent)
    panel:SetPoint("TOPLEFT", QuestLogFrame, "TOPRIGHT", -1, -73)
    panel:SetPoint("BOTTOMLEFT", QuestLogFrame, "BOTTOMRIGHT", -1, 9)
    panel:SetWidth(330)
    panel:SetFrameStrata("HIGH")
    panel:SetClampedToScreen(true)
    panel:SetBackdrop({edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", edgeSize = 12})
    local parchment = CreateFrame("Frame", nil, panel)
    parchment:SetPoint("TOPLEFT", 5, -5)
    parchment:SetPoint("BOTTOMRIGHT", -25, 24)
    local baseLevel = panel:GetFrameLevel()
    parchment:SetFrameLevel(baseLevel + 1)

    local gutter = panel:CreateTexture(nil, "BACKGROUND")
    gutter:SetTexture("Interface\\Buttons\\WHITE8X8")
    gutter:SetVertexColor(0.09, 0.08, 0.07, 1)
    gutter:SetPoint("TOPLEFT", parchment, "TOPRIGHT")
    gutter:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -5, 24)

    local function tile(file, topAnchor, left, bottomAnchor, right, u1, u2, v1, v2)
        local texture = parchment:CreateTexture(nil, "BACKGROUND")
        texture:SetTexture("Interface\\QuestFrame\\UI-QuestDetails-" .. file)
        texture:SetTexCoord(u1, u2, v1, v2)
        texture:SetPoint("TOPLEFT", parchment, topAnchor, left, 0)
        texture:SetPoint("BOTTOMRIGHT", parchment, bottomAnchor, right, 0)
    end
    tile("TopLeft", "TOPLEFT", 0, "LEFT", 237, 20/256, 1, 74/256, 1)
    tile("BotLeft", "LEFT", 0, "BOTTOMLEFT", 237, 20/256, 1, 0, 158/256)
    tile("TopRight", "TOPLEFT", 237, "RIGHT", 0, 0, 0.5, 74/256, 1)
    tile("BotRight", "LEFT", 237, "BOTTOMRIGHT", 0, 0, 0.5, 0, 158/256)
    panel:SetBackdropBorderColor(0.72, 0.70, 0.65, 1)
    scroll = CreateFrame("ScrollFrame", "MultiBotQuestProgressScroll", panel, "UIPanelScrollFrameTemplate")
    scroll:SetFrameLevel(baseLevel + 2)
    scroll:SetPoint("TOPLEFT", parchment, "TOPLEFT", 9, -8)
    scroll:SetPoint("BOTTOMRIGHT", parchment, "BOTTOMRIGHT", -3, 8)
    page = CreateFrame("Frame", nil, scroll)
    page:SetWidth(280)
    page:SetHeight(1)
    scroll:SetScrollChild(page)
    local footer = panel:CreateTexture(nil, "BORDER")
    footer:SetTexture("Interface\\QuestFrame\\UI-QuestLogDualPane-RIGHT")
    footer:SetTexCoord(8/256, 82/256, 413/512, 432/512)
    footer:SetPoint("TOPLEFT", panel, "BOTTOMLEFT", 5, 24)
    footer:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -5, 4)

    local close = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    close:SetFrameLevel(baseLevel + 2)
    close:SetPoint("BOTTOMRIGHT", -5, 4)
    close:SetWidth(74)
    close:SetHeight(20)
    close:SetText(CLOSE)
    close:SetScript("OnClick", function()
        panelDismissed = true
        selected = nil
        panel:Hide()
    end)
    panel:Hide()
end

local function progressText(objective, snapshot, status)
    if status == "C" then return objective.required .. "/" .. objective.required .. " (Complete)" end
    if not snapshot then return "Checking bags..." end
    if not snapshot.items then return "Unavailable" end
    local count = objective.id and snapshot.items[objective.id]
    if not count then
        count = 0
        local unknown = false
        for id, quantity in pairs(snapshot.items) do
            local name = GetItemInfo(id)
            if name == objective.name then count = count + quantity
            elseif not name then unknown = true end
        end
        if unknown and not objective.id and count < objective.required then return "Unavailable" end
    end
    count = math.min(count, objective.required)
    return count .. "/" .. objective.required .. (count == objective.required and " (Complete)" or "")
end

local function rowsFor(view)
    local rows = {}
    local names = {}
    for name in pairs(quests) do
        if party[name] then names[#names + 1] = name end
    end
    table.sort(names)
    if #names == 0 then
        rows[1] = {text = not next(party) and "No party members." or questUnavailable and "Bot quest progress unavailable."
            or questTime and "No party bots reported by the bridge." or "Requesting bot quest logs..."}
    end
    for _, name in ipairs(names) do
        local status = quests[name][view.id]
        rows[#rows + 1] = {text = name, value = status == "C" and "Ready to turn in" or status == "I" and "In log" or "Not in log", class = party[name]}
        if status then
            for _, objective in ipairs(view.items) do
                rows[#rows + 1] = {text = objective.name, value = progressText(objective, bags[name], status), objective = true}
            end
        end
    end
    return rows
end

local function draw()
    if hovered then
        local owner = hovered.owner
        if not owner:IsVisible() or hovered.resolve(owner) ~= hovered.id then
            hovered = nil
            tip:Hide()
        else
            tip:SetOwner(owner, "ANCHOR_CURSOR")
            tip:ClearLines()
            tip:AddLine("MultiBot Quest Progress", 0.76, 0.53, 0.31)
            if hovered.title then tip:AddLine(hovered.title, 1, 1, 1, true) end
            for _, row in ipairs(rowsFor(hovered)) do
                local color = row.class and RAID_CLASS_COLORS[row.class] or {r = 1, g = 1, b = 1}
                if row.value then
                    tip:AddDoubleLine((row.objective and "  " or "") .. row.text, row.value,
                        color.r, color.g, color.b, 0.88, 0.88, 0.88)
                else
                    tip:AddLine(row.text, 0.75, 0.75, 0.75, true)
                end
            end
            tip:Show()
        end
    end
    if not selected or not panel or not QuestLogFrame:IsVisible() then return end
    local function addText(index, text, title, objective, y)
        local font = labels[index]
        if not font then
            font = page:CreateFontString(nil, "ARTWORK")
            labels[index] = font
        end
        font:SetFontObject(title and QuestTitleFont or QuestFont)
        if objective then
            local face, size, flags = QuestFont:GetFont()
            font:SetFont(face, size * 0.9, flags)
        else
            local face, size, flags = (title and QuestTitleFont or QuestFont):GetFont()
            font:SetFont(face, size, flags)
        end
        font:ClearAllPoints()
        font:SetPoint("TOPLEFT", page, "TOPLEFT", objective and 8 or 0, -y)
        font:SetWidth(objective and 270 or 278)
        font:SetJustifyH("LEFT")
        if objective then
            font:SetTextColor(0.24, 0.24, 0.24)
        else
            font:SetTextColor(0.17, 0.10, 0.05)
        end
        font:SetText(text)
        font:Show()
        return y + font:GetStringHeight() + (title and 8 or objective and 3 or 6)
    end
    local index, y = 2, addText(1, selected.title or "Party quest progress", true, false, 2)
    for _, row in ipairs(rowsFor(selected)) do
        local text = row.value and (row.text .. ": " .. row.value) or row.text
        y = addText(index, text, false, row.objective, y)
        index = index + 1
    end
    for i = index, #labels do labels[i]:Hide() end
    page:SetHeight(math.max(y + 8, 1))
    panel:Show()
end

local function send(kind, name)
    local now = GetTime()
    sequence = sequence + 1
    local token = "mbqp" .. math.floor(now * 1000) .. "x" .. sequence
    pending = {kind = kind, name = name, token = token, deadline = now + TIMEOUT,
               results = {}, completed = {}, items = {}, bagRanges = {}, slots = {}}
    nextSend = now + SEND_INTERVAL
    local request = kind == "quests" and ("QUESTS~ALL~~" .. token) or ("INVENTORY_EXACT~" .. name .. "~" .. token)
    SendAddonMessage("MBOT", "GET~" .. request, "WHISPER", UnitName("player"))
end

local function worker()
    local now = GetTime()
    if pending then
        if now < pending.deadline then return end
        if pending.kind == "quests" then questTime, questUnavailable = now, true
        else bags[pending.name] = {time = now} end
        pending = nil
        draw()
    end
    local view = hovered or selected
    if not view or not next(party) then frame:SetScript("OnUpdate", nil); return end
    if now < nextSend then return end
    if not questTime then send("quests"); return end
    if #view.items > 0 then
        for name, log in pairs(quests) do
            local snapshot = bags[name]
            if party[name] and log[view.id] == "I" and (not snapshot or now - snapshot.time >= CACHE_SECONDS) then
                send("inventory", name)
                return
            end
        end
    end
    frame:SetScript("OnUpdate", nil)
end

local elapsed = 0
tick = function(_, dt)
    elapsed = elapsed + dt
    if elapsed < 0.15 then return end
    elapsed = 0
    worker()
end

local function receive(message)
    if not pending then return end
    local f = {}
    for field in (message .. "~"):gmatch("(.-)~") do f[#f + 1] = field end
    local op, request = f[1], pending
    if request.kind == "quests" then
        if op == "QUESTS_DONE" and f[2] == request.token and f[3] == "ALL" then
            quests, questTime, pending, questUnavailable = request.completed, GetTime(), nil, false
            draw()
            return
        end
        if f[3] ~= request.token or f[4] ~= "ALL" then return end
        local name = (f[2] or ""):gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end)
        if not party[name] then return end
        if op == "QUESTS_BEGIN" then request.results[name] = {}
        elseif op == "QUESTS_ITEM" and request.results[name] then
            local id = tonumber(f[6])
            if id and id > 0 and (f[5] == "I" or f[5] == "C") then request.results[name][id] = f[5] end
        elseif op == "QUESTS_END" then request.completed[name] = request.results[name] end
    elseif f[2] == request.name and f[3] == request.token then
        if op == "INV_EXACT_BEGIN" then request.begun = true
        elseif op == "INV_EXACT_ERROR" then request.failed = true
        elseif op == "INV_BAG" and request.begun and (f[4] == "BACKPACK" or f[4] == "BAG") then
            local bag, first, count = tonumber(f[5]), tonumber(f[6]), tonumber(f[7])
            if bag and first and count and first + count <= 256 then request.bagRanges[bag] = {first, first + count} end
        elseif op == "INV_ITEM_LOC" and request.begun then
            local bag, slot, id, count = tonumber(f[4]), tonumber(f[5]), tonumber(f[6]), tonumber(f[7])
            local range = bag and request.bagRanges[bag]
            local key = bag and slot and bag * 256 + slot
            if range and slot and slot >= range[1] and slot < range[2] and id and id > 0 and count and count > 0 and not request.slots[key] then
                request.slots[key] = true
                request.items[id] = (request.items[id] or 0) + count
            end
        elseif op == "INV_EXACT_END" then
            bags[request.name] = {time = GetTime(), items = request.begun and not request.failed and request.bagRanges[255] and request.items or nil}
            pending = nil
            draw()
        end
    end
end

local function onEnter(line, resolve)
    local id, title, index = resolve(line)
    if not id then return end
    party = partyMembers()
    if not next(party) then return end
    if questTime and GetTime() - questTime >= CACHE_SECONDS and not pending then
        quests, questTime, questUnavailable = {}, nil, false
    end
    hovered = {owner = line, id = id, title = title, resolve = resolve, items = questItems(id, index)}
    draw()
    frame:SetScript("OnUpdate", tick)
end

local function hide(line)
    if hovered and hovered.owner == line then hovered = nil; tip:Hide() end
end

local function hookLine(line, resolve)
    if not line or hooked[line] then return end
    hooked[line] = true
    line:HookScript("OnEnter", function(self) onEnter(self, resolve) end)
    line:HookScript("OnLeave", hide)
    line:HookScript("OnHide", hide)
end

local function attach()
    if pool or not QuestieLoader then return end
    pool = QuestieLoader:ImportModule("TrackerLinePool")
    db = QuestieLoader:ImportModule("QuestieDB")
    hooksecurefunc(pool, "GetNextLine", function() hookLine(pool.GetCurrentLine(), trackerQuest) end)
    for i = 1, pool.GetHighestIndex() do hookLine(pool.GetLine(i), trackerQuest) end
end

local function watchQuest(button)
    if button.type == "QUEST" and button.index then
        return questAt(GetQuestIndexForWatch(button.index))
    end
end

local function logQuest(button)
    return questAt(button:GetID())
end

local function attachWatch()
    local index = 1
    while _G["WatchFrameLinkButton" .. index] do
        hookLine(_G["WatchFrameLinkButton" .. index], watchQuest)
        index = index + 1
    end
end

local function isGrouped()
    return GetNumPartyMembers() > 0 or GetNumRaidMembers() > 0
end

local function selectQuest()
    if panelDismissed or not QuestLogFrame or not QuestLogFrame:IsVisible() then return end
    if not isGrouped() then
        selected = nil
        if panel then panel:Hide() end
        return
    end
    local index = GetQuestLogSelection()
    local id, title = questAt(index)
    if not id then
        selected = nil
        if panel then panel:Hide() end
        return
    end
    party = partyMembers()
    createPanel()
    panel:SetScale(QuestLogFrame:GetEffectiveScale() / UIParent:GetEffectiveScale())
    if not selected or selected.id ~= id then scroll:SetVerticalScroll(0) end
    if questTime and GetTime() - questTime >= CACHE_SECONDS and not pending then
        quests, questTime, questUnavailable = {}, nil, false
    end
    selected = {id = id, title = title, items = questItems(id, index)}
    draw()
    frame:SetScript("OnUpdate", tick)
end

local function attachLog()
    local buttons = QuestLogScrollFrame and QuestLogScrollFrame.buttons
    for _, button in ipairs(buttons or {}) do hookLine(button, logQuest) end
end

frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("PARTY_MEMBERS_CHANGED")
frame:RegisterEvent("RAID_ROSTER_UPDATE")
frame:RegisterEvent("CHAT_MSG_ADDON")
frame:SetScript("OnEvent", function(_, event, prefix, message, channel, sender)
    if event == "CHAT_MSG_ADDON" then
        if prefix == "MBOT" and channel == "WHISPER" and sender and sender:gsub("%-.*$", "") == UnitName("player") then receive(message) end
    elseif event == "PLAYER_LOGIN" then
        attach()
        if WatchFrame_Update then hooksecurefunc("WatchFrame_Update", attachWatch) end
        if QuestLog_Update then hooksecurefunc("QuestLog_Update", attachLog) end
        attachWatch()
        attachLog()
        if QuestLogFrame then
            QuestLogFrame:HookScript("OnShow", function()
                panelDismissed = false
                selectQuest()
            end)
            QuestLogFrame:HookScript("OnHide", function() selected = nil; if panel then panel:Hide() end end)
        end
        if QuestLog_SetSelection then hooksecurefunc("QuestLog_SetSelection", selectQuest) end
    else
        local members = partyMembers()
        local changed = event == "PLAYER_ENTERING_WORLD" or (selected and not isGrouped())
        for name in pairs(party) do if not members[name] then changed = true end end
        for name in pairs(members) do if not party[name] then changed = true end end
        party = members
        if changed then
            hovered, pending, questTime, quests, bags = nil, nil, nil, {}, {}
            questUnavailable = false
            tip:Hide()
            frame:SetScript("OnUpdate", nil)
            selectQuest()
        end
    end
end)




