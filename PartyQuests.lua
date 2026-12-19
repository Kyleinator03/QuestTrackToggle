local _, ns = ...

local PREFIX, SEP, REC = "QTT1", "^", "~"
local CHUNK_SIZE, BURST, TICK = 180, 8, 0.2
local SYNC_DELAY, HELLO_COOLDOWN, REQUEST_WAIT, QUEUED_WAIT, ACCEPT_WAIT = 2, 10, 20, 120, 120
local FIRST_WAIT, STALL_WAIT = 10, 30
local OFFER_POPUP, OFFER_IDS, OFFER_WAIT = "QUESTTRACKTOGGLE_ABANDON_TOO", 18, 1.5
local OTHER_ZONE = "Other"
local READY_CHECK = "Interface\\RaidFrame\\ReadyCheck-"
local PAD, TITLE_WIDTH, COL_WIDTH = 12, 230, 70
local ROW_HEIGHT, HEADER_HEIGHT, MIN_ROWS, MAX_LIST_HEIGHT = 18, 64, 3, 400
local ZONE_GAP, QUEST_INDENT, TOTAL_HEIGHT = 4, 36, 24
local BAR_WIDTH, BAR_HEIGHT = 58, 12
local SCROLLBAR_WIDTH, OPEN_WIDTH, OPEN_HEIGHT, STRIP_HEIGHT = 22, 70, 22, 37

local members, assembling, requested, requestQueue, autoAccept = {}, {}, {}, {}, {}
local loadingUntil, wanted, activeRequest = {}, {}, nil
local arriving, offers, offerShown = {}, {}, false
local outbox, tokens, ticker = {}, BURST, nil
local lastSent, rev, syncTimer, forceSync, lastHello = nil, 0, nil, false, -HELLO_COOLDOWN
local window, openButton, updatePending
local UpdateWindow, ProcessRequests, RequestNext

local function QueueUpdate()
    if updatePending then
        return
    end
    updatePending = true
    C_Timer.After(0, function()
        updatePending = false
        UpdateWindow()
    end)
end

local function Clean(text)
    return (tostring(text or ""):gsub("[%^~]", ""))
end

local function Join(kind, ...)
    return table.concat({ kind, UnitGUID("player"), ... }, SEP)
end

local function FullName(unit)
    return GetUnitName(unit, true) or UnitName(unit)
end

local function NameColor(unit, online)
    if not online then
        return { r = 0.5, g = 0.5, b = 0.5 }
    end
    local _, class = UnitClass(unit)
    return class and RAID_CLASS_COLORS[class] or { r = 1, g = 1, b = 1 }
end

local function PartyMembers()
    local list = {}
    for i = 1, GetNumSubgroupMembers() do
        local unit = "party" .. i
        local guid = UnitExists(unit) and UnitGUID(unit)
        if guid then
            local online = UnitIsConnected(unit)
            list[#list + 1] = {
                unit = unit, guid = guid, name = FullName(unit), online = online, color = NameColor(unit, online),
            }
        end
    end
    return list
end

local function UnitForGUID(guid)
    for i = 1, GetNumSubgroupMembers() do
        local unit = "party" .. i
        if UnitGUID(unit) == guid then
            return unit
        end
    end
end

local function StartLoading(guid, wait)
    loadingUntil[guid] = GetTime() + wait
    C_Timer.After(wait + 0.1, QueueUpdate)
    QueueUpdate()
end

local function WatchForLogs()
    for _, m in ipairs(PartyMembers()) do
        if not m.online then
            loadingUntil[m.guid] = nil
        elseif not members[m.guid] and not loadingUntil[m.guid] then
            StartLoading(m.guid, FIRST_WAIT)
        end
    end
end

local function Drain()
    while tokens >= 1 and #outbox > 0 do
        local item = table.remove(outbox, 1)
        if IsInGroup() then
            C_ChatInfo.SendAddonMessage(PREFIX, item.msg, "PARTY")
        end
        tokens = tokens - 1
    end
end

local function Tick()
    tokens = math.min(BURST, tokens + TICK)
    Drain()
    if #outbox == 0 and tokens >= BURST then
        ticker:Cancel()
        ticker = nil
    end
end

-- The client drops addon messages past a short burst, so everything goes through this paced queue.
local function Send(msg, kind)
    if not IsInGroup() then
        return
    end
    outbox[#outbox + 1] = { msg = msg, kind = kind }
    Drain()
    if not ticker then
        ticker = C_Timer.NewTicker(TICK, Tick)
    end
end

local function MyQuests()
    local quests, order, zone = {}, {}, ""
    for i = 1, ns.NumLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if info and info.isHeader then
            zone = Clean(info.title)
        elseif ns.IsQuestEntry(info) then
            local id = info.questID
            quests[id] = {
                id = id, level = info.level or 0, zone = zone, title = Clean(info.title or ("Quest " .. id)),
                pushable = C_QuestLog.IsPushableQuest(id) == true,
            }
            order[#order + 1] = id
        end
    end
    return { quests = quests, order = order }
end

local function Serialize(data)
    local parts = {}
    for _, id in ipairs(data.order) do
        local q = data.quests[id]
        parts[#parts + 1] = table.concat({ id, q.level, q.pushable and 1 or 0, q.zone, q.title }, SEP)
    end
    return table.concat(parts, REC)
end

local function Deserialize(text)
    local quests, order = {}, {}
    for record in text:gmatch("[^~]+") do
        local id, level, pushable, zone, title = record:match("^(%d+)%^(%-?%d+)%^([01])%^([^%^]*)%^(.*)$")
        id = tonumber(id)
        if id then
            quests[id] = { id = id, level = tonumber(level), pushable = pushable == "1", zone = zone, title = title }
            order[#order + 1] = id
        end
    end
    return { quests = quests, order = order }
end

local function SendSnapshot()
    syncTimer = nil
    local force = forceSync
    forceSync = false
    if not IsInGroup() then
        lastSent = nil
        return
    end
    local text = Serialize(MyQuests())
    if text == lastSent and not force then
        return
    end
    lastSent = text
    rev = rev + 1
    for i = #outbox, 1, -1 do
        if outbox[i].kind == "snapshot" then
            table.remove(outbox, i)
        end
    end
    local n = math.max(1, math.ceil(#text / CHUNK_SIZE))
    Send(Join("S", rev, n), "snapshot")
    for i = 1, n do
        Send(Join("C", rev, i, text:sub((i - 1) * CHUNK_SIZE + 1, i * CHUNK_SIZE)), "snapshot")
    end
end

local function ScheduleSnapshot(force)
    forceSync = forceSync or force == true
    if not syncTimer then
        syncTimer = C_Timer.NewTimer(SYNC_DELAY, SendSnapshot)
    end
end

local function SayHello()
    if not IsInGroup() or GetTime() - lastHello < HELLO_COOLDOWN then
        return
    end
    lastHello = GetTime()
    Send(Join("H"))
end

local function PruneMembers()
    if not IsInGroup() then
        wipe(members)
        wipe(assembling)
        wipe(loadingUntil)
        wipe(requestQueue)
        wipe(requested)
        wipe(wanted)
        activeRequest = nil
        wipe(arriving)
        wipe(offers)
        wipe(autoAccept)
        wipe(outbox)
        lastSent = nil
        return
    end
    for guid in pairs(members) do
        if not UnitForGUID(guid) then
            members[guid] = nil
        end
    end
    for guid in pairs(loadingUntil) do
        if not UnitForGUID(guid) then
            loadingUntil[guid] = nil
        end
    end
    for guid in pairs(assembling) do
        if not UnitForGUID(guid) then
            assembling[guid] = nil
        end
    end
end

local function KnownTitle(id)
    local mine = MyQuests().quests[id]
    if mine then
        return mine.title
    end
    for _, data in pairs(members) do
        if data.quests[id] then
            return data.quests[id].title
        end
    end
    return "Quest " .. id
end

local function Reply(guid, id, kind, msg)
    Send(Join("R", guid, id, kind, Clean(msg):sub(1, 150)))
end

local function OnRequest(guid, id)
    for _, r in ipairs(requestQueue) do
        if r.guid == guid and r.id == id then
            return
        end
    end
    requestQueue[#requestQueue + 1] = { guid = guid, id = id }
    if ns.GetSharing() then
        Reply(guid, id, "QUEUED")
    end
    ProcessRequests()
end

function ProcessRequests()
    while not ns.GetSharing() and #requestQueue > 0 do
        local r = table.remove(requestQueue, 1)
        local unit = UnitForGUID(r.guid)
        local mine = MyQuests().quests[r.id]
        if unit and not mine then
            Reply(r.guid, r.id, "MISSING")
        elseif unit and not mine.pushable then
            Reply(r.guid, r.id, "UNSHAREABLE")
        elseif unit then
            local name = UnitName(unit)
            ns.Print(("%s asked for %s; sharing it."):format(FullName(unit), mine.title))
            ns.StartSharing({ { questID = r.id, title = mine.title } }, mine.title, {
                quiet = true, request = { guid = r.guid, name = name, id = r.id },
            })
        end
    end
end

local function OnRequestResult(guid, id, kind, msg)
    local unit = UnitForGUID(guid)
    local name = unit and FullName(unit) or "A party member"
    local title = KnownTitle(id)
    if kind == "QUEUED" then
        requested[id] = { untilTime = GetTime() + QUEUED_WAIT, name = name }
        autoAccept[id] = { untilTime = GetTime() + ACCEPT_WAIT, name = name }
        C_Timer.After(QUEUED_WAIT + 0.1, QueueUpdate)
        if activeRequest and activeRequest.id == id then
            activeRequest.untilTime = GetTime() + QUEUED_WAIT
            C_Timer.After(QUEUED_WAIT + 0.1, RequestNext)
        end
        ns.Print(("%s is busy sharing; your request for %s is queued."):format(name, title))
        QueueUpdate()
        return
    end
    requested[id] = nil
    autoAccept[id] = nil
    if activeRequest and activeRequest.id == id then
        activeRequest = nil
        C_Timer.After(0.5, RequestNext)
    end
    QueueUpdate()
    if kind == "ACCEPTED" or kind == "DECLINED" then
        return
    end
    local reason
    if kind == "MISSING" then
        reason = "they no longer have it"
    elseif kind == "UNSHAREABLE" then
        reason = "it can't be shared"
    elseif msg ~= "" then
        reason = msg:gsub("%.$", "")
    else
        local style = ns.CELL_STYLES[kind]
        reason = style and style.label or "no answer"
    end
    ns.Print(("Couldn't get %s from %s: %s."):format(title, name, reason))
end

local function OnQuestOffered()
    local pending = autoAccept[GetQuestID()]
    if pending and pending.untilTime > GetTime() then
        AcceptQuest()
    end
end

local function OnQuestAccepted(...)
    -- Some clients pass (logIndex, questID), others just (questID).
    local first, second = ...
    local id = second or first
    local pending = autoAccept[id]
    if not pending then
        return
    end
    autoAccept[id] = nil
    requested[id] = nil
    if pending.untilTime > GetTime() then
        ns.Print(("Accepted %s from %s."):format(KnownTitle(id), pending.name))
    end
end

local function AnnounceAbandon(ids, zone)
    for i = 1, #ids, OFFER_IDS do
        Send(Join("A", Clean(zone), table.concat(ids, ",", i, math.min(#ids, i + OFFER_IDS - 1))))
    end
end

local function ShowNextOffer()
    if offerShown or InCombatLockdown() then
        return
    end
    while #offers > 0 do
        local offer = offers[1]
        local mine, quests = MyQuests().quests, {}
        for _, id in ipairs(offer.ids) do
            if mine[id] and ns.CanAbandon(id) then
                quests[#quests + 1] = { questID = id, title = mine[id].title }
            end
        end
        if #quests > 0 then
            local list, ids = ns.ListQuests(quests)
            local data = { ids = ids, zone = offer.zone }
            local text = ("%s abandoned %s that you also have. Abandon %s too?\n\n%s"):format(
                offer.name, ns.DescribeQuests(#quests, data), #quests == 1 and "it" or "them", list)
            local popup = StaticPopup_Show(OFFER_POPUP, text, nil, data)
            if not popup then
                C_Timer.After(5, ShowNextOffer)
                return
            end
            offerShown = true
            popup:Raise()
            table.remove(offers, 1)
            return
        end
        table.remove(offers, 1)
    end
end

StaticPopupDialogs[OFFER_POPUP] = {
    text = "%s",
    button1 = YES,
    button2 = NO,
    OnAccept = function(_, data)
        ns.AbandonQuests(data)
    end,
    OnHide = function()
        offerShown = false
        C_Timer.After(0.5, ShowNextOffer)
    end,
    showAlert = true,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

-- A big group arrives as several messages, so wait for a pause before showing one popup.
local function OnAbandonNews(guid, zone, idText)
    local offer = arriving[guid]
    if not offer then
        offer = { name = FullName(UnitForGUID(guid)), ids = {}, zone = zone ~= "" and zone or nil }
        arriving[guid] = offer
    elseif offer.zone ~= zone then
        offer.zone = nil
    end
    for id in idText:gmatch("%d+") do
        offer.ids[#offer.ids + 1] = tonumber(id)
    end
    local count = #offer.ids
    C_Timer.After(OFFER_WAIT, function()
        if arriving[guid] == offer and #offer.ids == count then
            arriving[guid] = nil
            offers[#offers + 1] = offer
            ShowNextOffer()
        end
    end)
end

local function OnAddonMessage(prefix, text, channel)
    if prefix ~= PREFIX or channel ~= "PARTY" or type(text) ~= "string" then
        return
    end
    local kind, guid, rest = text:match("^(%a)%^([^%^]+)%^?(.*)$")
    if not kind or guid == UnitGUID("player") or not UnitForGUID(guid) then
        return
    end
    if kind == "H" then
        ScheduleSnapshot(true)
    elseif kind == "S" then
        local r, n = rest:match("^(%d+)%^(%d+)$")
        if r then
            assembling[guid] = { rev = r, n = tonumber(n), parts = {}, got = 0 }
            if not members[guid] then
                StartLoading(guid, STALL_WAIT)
            end
        end
    elseif kind == "C" then
        local r, i, chunk = rest:match("^(%d+)%^(%d+)%^(.*)$")
        local a = assembling[guid]
        i = tonumber(i)
        if a and a.rev == r and i and i <= a.n and not a.parts[i] then
            a.parts[i] = chunk
            a.got = a.got + 1
            if a.got == a.n then
                assembling[guid] = nil
                members[guid] = Deserialize(table.concat(a.parts))
                loadingUntil[guid] = nil
                QueueUpdate()
            elseif not members[guid] then
                StartLoading(guid, STALL_WAIT)
            end
        end
    elseif kind == "A" then
        local zone, ids = rest:match("^([^%^]*)%^([%d,]+)$")
        if ids then
            OnAbandonNews(guid, (zone:gsub("|", "")), ids)
        end
    elseif kind == "Q" then
        local target, id = rest:match("^([^%^]+)%^(%d+)$")
        if target == UnitGUID("player") then
            OnRequest(guid, tonumber(id))
        end
    elseif kind == "R" then
        local target, id, result, msg = rest:match("^([^%^]+)%^(%d+)%^([%u_]+)%^?(.*)$")
        if target == UnitGUID("player") then
            OnRequestResult(guid, tonumber(id), result, msg)
        end
    end
end

ns.OnSharingFinished = function(run)
    local req = run.request
    if req then
        local entry = run.entries[1]
        local result = entry and entry.results[req.name]
        local kind = result and result.kind or (entry and entry.unsharable and "UNSHAREABLE") or "TIMEOUT"
        Reply(req.guid, req.id, kind, result and result.msg)
    end
    C_Timer.After(0.5, ProcessRequests)
    QueueUpdate()
end

ns.OnShareChanged = QueueUpdate

local function Columns()
    local cols = { {
        unit = "player", name = FullName("player"), online = true, me = true,
        color = NameColor("player", true), data = MyQuests(),
    } }
    for _, m in ipairs(PartyMembers()) do
        m.data = members[m.guid]
        m.loading = m.online and not m.data and (loadingUntil[m.guid] or 0) > GetTime()
        cols[#cols + 1] = m
    end
    return cols
end

local function ZoneBefore(a, b)
    if (a.name == OTHER_ZONE) ~= (b.name == OTHER_ZONE) then
        return b.name == OTHER_ZONE
    end
    return a.name < b.name
end

local function QuestBefore(a, b)
    if a.level ~= b.level then
        return a.level < b.level
    end
    if a.title ~= b.title then
        return a.title < b.title
    end
    return a.id < b.id
end

local function BuildZones(cols)
    local zones, byName, seen = {}, {}, {}
    for _, col in ipairs(cols) do
        if col.data then
            for _, id in ipairs(col.data.order) do
                local q = col.data.quests[id]
                if not seen[id] then
                    seen[id] = true
                    local zoneName = q.zone ~= "" and q.zone or OTHER_ZONE
                    local zone = byName[zoneName]
                    if not zone then
                        zone = { name = zoneName, quests = {} }
                        byName[zoneName] = zone
                        zones[#zones + 1] = zone
                    end
                    zone.quests[#zone.quests + 1] = q
                end
            end
        end
    end
    table.sort(zones, ZoneBefore)
    for _, zone in ipairs(zones) do
        table.sort(zone.quests, QuestBefore)
    end
    return zones
end

local function IsCompletedByMe(id)
    return C_QuestLog.IsQuestFlaggedCompleted ~= nil and C_QuestLog.IsQuestFlaggedCompleted(id) == true
end

local function Has(col, id)
    if col.data then
        return col.data.quests[id] ~= nil
    end
    return col.online and C_QuestLog.IsUnitOnQuest(col.unit, id) == true
end

local function CountOnline(cols)
    local online = 0
    for i = 2, #cols do
        if cols[i].online then
            online = online + 1
        end
    end
    return online
end

local function ShareState(id, cols)
    local mine = cols[1].data.quests[id]
    if not mine then
        return false, "You don't have this quest."
    end
    if not mine.pushable then
        return false, "This quest can't be shared."
    end
    if #cols == 1 then
        return false, "You're not in a party."
    end
    local online = CountOnline(cols)
    if online == 0 then
        return false, "Nobody else in your party is online."
    end
    local sharing = ns.GetSharing()
    if sharing then
        return false, ("Already sharing %s."):format(sharing.label)
    end
    local missing = {}
    for i = 2, #cols do
        if cols[i].online and not Has(cols[i], id) then
            missing[#missing + 1] = cols[i].name
        end
    end
    if #missing == 0 then
        return false, online < #cols - 1 and "Everyone online already has it." or "Everyone in your party already has it."
    end
    return true, "Share with " .. table.concat(missing, ", ") .. "."
end

local function LogIsFull(cols)
    return #cols[1].data.order >= C_QuestLog.GetMaxNumQuestsCanAccept()
end

local function IsWanted(id)
    for _, wantedID in ipairs(wanted) do
        if wantedID == id then
            return true
        end
    end
    return false
end

local function RequestState(id, cols)
    if cols[1].data.quests[id] then
        return false, "You already have this quest."
    end
    if IsCompletedByMe(id) then
        return false, "You've already completed this quest."
    end
    local pending = requested[id]
    if pending and pending.untilTime > GetTime() then
        return false, ("Waiting for %s to share it."):format(pending.name)
    end
    if IsWanted(id) then
        return false, "Already waiting to be requested."
    end
    if LogIsFull(cols) then
        return false, "Your quest log is full."
    end
    local blocked
    for i = 2, #cols do
        local q = cols[i].data and cols[i].data.quests[id]
        if q and cols[i].online then
            if q.pushable then
                return true, ("Ask %s to share it with you."):format(cols[i].name), cols[i]
            end
            blocked = blocked or ("%s's copy can't be shared."):format(cols[i].name)
        end
    end
    if blocked then
        return false, blocked
    end
    for i = 2, #cols do
        local col = cols[i]
        if not col.data and Has(col, id) then
            if col.loading then
                return false, ("Still loading %s's quest log."):format(col.name)
            end
            return false, ("%s has this quest, but needs QuestTrackToggle for you to request it."):format(col.name)
        end
    end
    return false, "Nobody online can share it."
end

local function SavePosition(self)
    self:StopMovingOrSizing()
    local point, _, relativePoint, x, y = self:GetPoint()
    QuestTrackToggleDB.partyPos = { point, relativePoint, x, y }
end

local function SendRequest(id, holder)
    Send(Join("Q", holder.guid, id))
    requested[id] = { untilTime = GetTime() + REQUEST_WAIT, name = holder.name }
    autoAccept[id] = { untilTime = GetTime() + ACCEPT_WAIT, name = holder.name }
    C_Timer.After(REQUEST_WAIT + 0.1, QueueUpdate)
    QueueUpdate()
end

function RequestNext()
    if activeRequest and activeRequest.untilTime > GetTime() then
        return
    end
    activeRequest = nil
    while #wanted > 0 do
        local cols = Columns()
        if LogIsFull(cols) then
            ns.Print(("Your quest log is full; %d quest%s not requested."):format(#wanted, #wanted == 1 and "" or "s"))
            wipe(wanted)
            break
        end
        local id = table.remove(wanted, 1)
        local ok, _, holder = RequestState(id, cols)
        if ok then
            SendRequest(id, holder)
            activeRequest = { id = id, untilTime = GetTime() + REQUEST_WAIT }
            C_Timer.After(REQUEST_WAIT + 0.1, RequestNext)
            return
        end
    end
    QueueUpdate()
end

local function ZoneShareState(zone, cols)
    local quests = {}
    for _, q in ipairs(zone.quests) do
        if ShareState(q.id, cols) then
            quests[#quests + 1] = { questID = q.id, title = q.title }
        end
    end
    local sharing = ns.GetSharing()
    if #quests > 0 then
        return quests, "Share your quests here that someone in your party is missing."
    elseif #cols == 1 then
        return quests, "You're not in a party."
    elseif CountOnline(cols) == 0 then
        return quests, "Nobody else in your party is online."
    elseif sharing then
        return quests, ("Already sharing %s."):format(sharing.label)
    end
    return quests, "You have no shareable quests here that anyone online is missing."
end

local function ZoneRequestState(zone, cols)
    local ids, waiting = {}, false
    for _, q in ipairs(zone.quests) do
        local pending = requested[q.id]
        if RequestState(q.id, cols) then
            ids[#ids + 1] = q.id
        elseif IsWanted(q.id) or (pending and pending.untilTime > GetTime()) then
            waiting = true
        end
    end
    if #ids > 0 then
        return ids, "Ask for the quests here that you're missing, one at a time."
    elseif waiting then
        return ids, "Already requested."
    elseif LogIsFull(cols) then
        return ids, "Your quest log is full."
    end
    return ids, "Nobody online can share a quest here that you need."
end

local function AbandonState(id, cols)
    if not cols[1].data.quests[id] then
        return false, "You don't have this quest."
    end
    if not ns.CanAbandon(id) then
        return false, "This quest can't be abandoned."
    end
    return true, "Remove it from your quest log. Asks for confirmation first."
end

local function ZoneAbandonState(zone, cols)
    local quests = {}
    for _, q in ipairs(zone.quests) do
        if AbandonState(q.id, cols) then
            quests[#quests + 1] = { questID = q.id, title = q.title }
        end
    end
    if #quests > 0 then
        return quests, "Remove all your quests here from your quest log. Asks for confirmation first."
    end
    return quests, "You have no quests here that can be abandoned."
end

local function AddAction(root, text, ok, reason, note, onClick)
    local button = root:CreateButton(text, onClick)
    button:SetEnabled(ok)
    button:SetTooltip(function(tooltip)
        tooltip:SetText(text)
        tooltip:AddLine(reason, 1, 1, 1, true)
        if ok and note then
            tooltip:AddLine(note, 0.6, 0.6, 0.6, true)
        end
    end)
end

local function AddAbandon(root, text, ok, reason, onClick)
    root:CreateDivider()
    AddAction(root, ok and "|cffff4d4d" .. text .. "|r" or text, ok, reason, nil, onClick)
end

local REQUEST_NOTE = "The game offers a shared quest to everyone in the party who is missing it."

local function OpenQuestMenu(id, title)
    local cols = Columns()
    MenuUtil.CreateContextMenu(window, function(_, root)
        root:CreateTitle(title)
        local canShare, shareReason = ShareState(id, cols)
        AddAction(root, "Share with party", canShare, shareReason, nil, function()
            if ShareState(id, Columns()) then
                ns.StartSharing({ { questID = id, title = title } }, title)
            end
            QueueUpdate()
        end)
        local canRequest, requestReason, holder = RequestState(id, cols)
        local text = holder and ("Request from " .. holder.name) or "Request from party"
        AddAction(root, text, canRequest, requestReason, REQUEST_NOTE, function()
            local ok, _, from = RequestState(id, Columns())
            if ok then
                SendRequest(id, from)
            end
        end)
        local canAbandon, abandonReason = AbandonState(id, cols)
        AddAbandon(root, "Abandon", canAbandon, abandonReason, function()
            if AbandonState(id, Columns()) then
                ns.ConfirmAbandon({ { questID = id, title = title } }, { onAbandoned = AnnounceAbandon })
            end
        end)
    end)
end

local function CountText(verb, n)
    if n == 0 then
        return verb .. " quests"
    end
    return ("%s %d quest%s"):format(verb, n, n == 1 and "" or "s")
end

local function OpenZoneMenu(zone)
    local cols = Columns()
    MenuUtil.CreateContextMenu(window, function(_, root)
        root:CreateTitle(zone.name)
        local quests, shareReason = ZoneShareState(zone, cols)
        AddAction(root, CountText("Share", #quests), #quests > 0, shareReason, nil, function()
            local current = ZoneShareState(zone, Columns())
            if #current > 0 then
                ns.StartSharing(current, zone.name .. " quests", { zone = zone.name })
            end
            QueueUpdate()
        end)
        local ids, requestReason = ZoneRequestState(zone, cols)
        AddAction(root, CountText("Request", #ids), #ids > 0, requestReason, REQUEST_NOTE, function()
            for _, id in ipairs((ZoneRequestState(zone, Columns()))) do
                wanted[#wanted + 1] = id
            end
            RequestNext()
        end)
        local mine, abandonReason = ZoneAbandonState(zone, cols)
        AddAbandon(root, CountText("Abandon", #mine), #mine > 0, abandonReason, function()
            ns.ConfirmAbandon((ZoneAbandonState(zone, Columns())), { zone = zone.name, onAbandoned = AnnounceAbandon })
        end)
    end)
end

local function TipOnEnter(self)
    if not self.tip then
        return
    end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    local color = self.tipColor
    if color then
        GameTooltip:SetText(self.tip, color.r, color.g, color.b)
    else
        GameTooltip:SetText(self.tip)
    end
    if self.tip2 then
        GameTooltip:AddLine(self.tip2, 1, 1, 1, true)
    end
    if self.tip3 then
        GameTooltip:AddLine(self.tip3, 0.6, 0.6, 0.6, true)
    end
    if self.hint then
        GameTooltip:AddLine(self.hint, 0.3, 1, 0.3, true)
    end
    GameTooltip:Show()
end

local function CreateWindow()
    local f = CreateFrame("Frame", "QuestTrackTogglePartyWindow", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    f:SetBackdropColor(0, 0, 0, 0.9)
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", SavePosition)
    local pos = QuestTrackToggleDB.partyPos
    if pos then
        f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else
        f:SetPoint("CENTER", 0, 60)
    end
    f:Hide()
    tinsert(UISpecialFrames, f:GetName())

    f.Title = f:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    f.Title:SetPoint("TOPLEFT", PAD, -PAD)
    f.Title:SetText("Party Quests")

    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", 0, 0)

    f.Scroll = CreateFrame("ScrollFrame", "QuestTrackTogglePartyScroll", f, "UIPanelScrollFrameTemplate")
    f.Scroll:SetPoint("TOPLEFT", PAD, -HEADER_HEIGHT)
    f.Scroll:SetPoint("BOTTOMRIGHT", -(PAD + SCROLLBAR_WIDTH), PAD + 22 + TOTAL_HEIGHT)
    f.Content = CreateFrame("Frame", nil, f.Scroll)
    f.Content:SetSize(1, 1)
    f.Scroll:SetScrollChild(f.Content)

    f.Total = CreateFrame("Frame", nil, f)
    f.Total:SetHeight(ROW_HEIGHT)
    f.Total:SetPoint("BOTTOMLEFT", PAD, PAD + 21)
    f.Total:SetPoint("BOTTOMRIGHT", -(PAD + SCROLLBAR_WIDTH), PAD + 21)
    f.Total.Line = f.Total:CreateTexture(nil, "ARTWORK")
    f.Total.Line:SetColorTexture(0.35, 0.45, 0.65, 0.8)
    f.Total.Line:SetHeight(1)
    f.Total.Line:SetPoint("BOTTOMLEFT", f.Total, "TOPLEFT", 0, 1)
    f.Total.Line:SetPoint("BOTTOMRIGHT", f.Total, "TOPRIGHT", 0, 1)
    f.Total.Text = f.Total:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    f.Total.Text:SetPoint("LEFT", 20, 0)
    f.Total.Text:SetText("Total quests")
    f.Total.cells = {}

    f.Status = f:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    f.Status:SetPoint("BOTTOMLEFT", PAD, PAD + 4)
    f.Status:SetPoint("BOTTOMRIGHT", -PAD, PAD + 4)
    f.Status:SetJustifyH("LEFT")
    f.Status:SetWordWrap(false)

    f.columns, f.rows = {}, {}
    f:SetScript("OnShow", function()
        SayHello()
        QueueUpdate()
    end)
    return f
end

local function GetColumn(j)
    local column = window.columns[j]
    if not column then
        column = CreateFrame("Frame", nil, window)
        column:SetSize(COL_WIDTH, 26)
        column:EnableMouse(true)
        for key, point in pairs({ First = "TOP", Last = "BOTTOM" }) do
            local text = column:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
            text:SetPoint(point)
            text:SetSize(COL_WIDTH - 4, 13)
            text:SetWordWrap(false)
            column[key] = text
        end
        column:SetScript("OnEnter", TipOnEnter)
        column:SetScript("OnLeave", GameTooltip_Hide)
        column.qttParty = true
        window.columns[j] = column
    end
    return column
end

local function IsZoneCollapsed(name)
    local collapsed = QuestTrackToggleDB.partyCollapsed
    return collapsed ~= nil and collapsed[name] == true
end

local function HeaderOnClick(self, button)
    if button == "RightButton" then
        OpenZoneMenu(self.zone)
        return
    end
    local name = self.zone.name
    local collapsed = QuestTrackToggleDB.partyCollapsed or {}
    QuestTrackToggleDB.partyCollapsed = collapsed
    collapsed[name] = not collapsed[name] or nil
    UpdateWindow()
end

local function RowPartOnMouseUp(self, button)
    local row = self:GetParent()
    if not self:IsMouseOver() then
        return
    end
    if row.Header:IsShown() then
        HeaderOnClick(row.Header, button)
    elseif button == "RightButton" then
        OpenQuestMenu(row.questID, row.title)
    end
end

local function RowPartOnEnter(self)
    self:GetParent().Glow:Show()
    TipOnEnter(self)
end

local function RowPartOnLeave(self)
    self:GetParent().Glow:Hide()
    GameTooltip_Hide()
end

local function GetRow(i)
    local row = window.rows[i]
    if not row then
        row = CreateFrame("Frame", nil, window.Content)
        row:SetHeight(ROW_HEIGHT)
        row.Bg = row:CreateTexture(nil, "BACKGROUND")
        row.Bg:SetAllPoints()
        row.Glow = row:CreateTexture(nil, "BORDER")
        row.Glow:SetAllPoints()
        row.Glow:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
        row.Glow:SetBlendMode("ADD")
        row.Glow:Hide()
        row.Header = CreateFrame("Button", nil, row)
        row.Header:SetAllPoints()
        row.Header:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        row.Header:SetScript("OnClick", HeaderOnClick)
        row.Header:SetScript("OnEnter", RowPartOnEnter)
        row.Header:SetScript("OnLeave", RowPartOnLeave)
        row.Header.hint = "Right-click for options"
        row.Header.qttParty = true
        row.Header.Icon = row.Header:CreateTexture(nil, "ARTWORK")
        row.Header.Icon:SetSize(14, 14)
        row.Header.Icon:SetPoint("LEFT", 2, 0)
        row.Header.Text = row.Header:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        row.Header.Text:SetPoint("LEFT", row.Header.Icon, "RIGHT", 4, 0)
        row.TitleHit = CreateFrame("Frame", nil, row)
        row.TitleHit:SetPoint("LEFT")
        row.TitleHit:SetSize(TITLE_WIDTH, ROW_HEIGHT)
        row.TitleHit:EnableMouse(true)
        row.TitleHit:SetScript("OnMouseUp", RowPartOnMouseUp)
        row.TitleHit.hint = "Right-click for options"
        row.TitleHit:SetScript("OnEnter", RowPartOnEnter)
        row.TitleHit:SetScript("OnLeave", RowPartOnLeave)
        row.TitleHit.qttParty = true
        row.Text = row.TitleHit:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        row.Text:SetPoint("LEFT", QUEST_INDENT, 0)
        row.Text:SetPoint("RIGHT", -4, 0)
        row.Text:SetJustifyH("LEFT")
        row.Text:SetWordWrap(false)
        row.cells = {}
        window.rows[i] = row
    end
    return row
end

local function SetPulse(cell, on)
    cell.pulsing = on
    if not on then
        if cell.Pulse then
            cell.Pulse:Stop()
        end
        return
    end
    if not cell.Pulse then
        cell.Pulse = cell.Text:CreateAnimationGroup()
        cell.Pulse:SetLooping("BOUNCE")
        local fade = cell.Pulse:CreateAnimation("Alpha")
        fade:SetFromAlpha(1)
        fade:SetToAlpha(0.25)
        fade:SetDuration(0.8)
        cell:SetScript("OnShow", function(self)
            if self.pulsing then
                self.Pulse:Play()
            end
        end)
    end
    if not cell.Pulse:IsPlaying() then
        cell.Pulse:Play()
    end
end

local function GetCell(row, j)
    local cell = row.cells[j]
    if not cell then
        cell = CreateFrame("Frame", nil, row)
        cell:SetSize(COL_WIDTH, ROW_HEIGHT)
        cell:SetPoint("LEFT", TITLE_WIDTH + (j - 1) * COL_WIDTH, 0)
        cell:SetFrameLevel(row:GetFrameLevel() + 2)
        cell:EnableMouse(true)
        if row.Header then
            cell:SetScript("OnMouseUp", RowPartOnMouseUp)
        end
        cell.Icon = cell:CreateTexture(nil, "ARTWORK")
        cell.Icon:SetSize(14, 14)
        cell.Icon:SetPoint("CENTER")
        cell.Text = cell:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        cell.Text:SetPoint("CENTER")
        cell:SetScript("OnEnter", row.Glow and RowPartOnEnter or TipOnEnter)
        cell:SetScript("OnLeave", row.Glow and RowPartOnLeave or GameTooltip_Hide)
        cell.qttParty = true
        row.cells[j] = cell
    end
    return cell
end

local function HideBar(cell)
    if cell.Bar then
        cell.Bar:Hide()
        cell.Fill:Hide()
    end
end

local function SetBar(cell, fraction, red, green, blue)
    if not cell.Bar then
        cell.Bar = cell:CreateTexture(nil, "BACKGROUND")
        cell.Bar:SetSize(BAR_WIDTH, BAR_HEIGHT)
        cell.Bar:SetPoint("CENTER")
        cell.Bar:SetColorTexture(0, 0, 0, 0.6)
        cell.Fill = cell:CreateTexture(nil, "BORDER")
        cell.Fill:SetPoint("LEFT", cell.Bar, "LEFT")
        cell.Fill:SetHeight(BAR_HEIGHT)
    end
    cell.Bar:Show()
    cell.Fill:SetShown(fraction > 0)
    if fraction > 0 then
        cell.Fill:SetWidth(BAR_WIDTH * fraction)
        cell.Fill:SetColorTexture(red, green, blue, 0.9)
    end
end

local function SetCell(cell, col, id)
    SetPulse(cell, false)
    HideBar(cell)
    cell.tip, cell.tip3, cell.tipColor = col.name, nil, col.color
    local q = col.data and col.data.quests[id]
    if Has(col, id) then
        cell.Icon:SetTexture(READY_CHECK .. "Ready")
        cell.Icon:SetDesaturated(q ~= nil and not q.pushable)
        cell.Icon:Show()
        cell.Text:Hide()
        cell.tip2 = (q and not q.pushable) and "Has this quest (can't be shared)" or "Has this quest"
    else
        cell.Icon:Hide()
        if col.me and IsCompletedByMe(id) then
            cell.Text:SetText("done")
            cell.Text:SetTextColor(0.3, 1, 0.3)
            cell.tip2 = "Already completed"
        else
            cell.Text:SetText("·")
            cell.Text:SetTextColor(0.5, 0.5, 0.5)
            cell.tip2 = col.online and "Doesn't have this quest" or "Offline"
        end
        cell.Text:Show()
    end
    if not col.data and not col.me then
        cell.tip3 = "No QuestTrackToggle data, so this relies on the game's own check."
    end
end

local function SetCountCell(cell, col, zone)
    cell.tip, cell.tip3, cell.tipColor = col.name, nil, col.color
    cell.Icon:Hide()
    cell.Text:Show()
    SetPulse(cell, col.loading)
    if col.loading then
        SetBar(cell, 0)
        cell.Text:SetText("?")
        cell.Text:SetTextColor(1, 1, 1)
        cell.tip2 = "Loading their quest log..."
        return
    end
    if not col.online and not col.data then
        HideBar(cell)
        cell.Text:SetText("offline")
        cell.Text:SetTextColor(0.5, 0.5, 0.5)
        cell.tip2 = "Offline"
        return
    end
    local count, total = 0, #zone.quests
    for _, q in ipairs(zone.quests) do
        if Has(col, q.id) then
            count = count + 1
        end
    end
    cell.Text:SetText(count)
    local shade = count == 0 and 0.5 or 1
    cell.Text:SetTextColor(shade, shade, shade)
    if not col.online or not col.data then
        SetBar(cell, count / total, 0.4, 0.4, 0.4)
    elseif count == total then
        SetBar(cell, 1, 0.15, 0.55, 0.2)
    else
        SetBar(cell, count / total, 0.7, 0.45, 0.1)
    end
    cell.tip2 = ("Has %d of %d quest%s in %s"):format(count, total, total == 1 and "" or "s", zone.name)
    if not col.online then
        cell.tip3 = "Offline, so this is their last known count."
    elseif not col.data then
        cell.tip3 = "No QuestTrackToggle data, so this count may be incomplete."
    end
end

local function SetTotalCell(cell, col)
    cell.tip, cell.tip3, cell.tipColor = col.name, nil, col.color
    cell.Icon:Hide()
    cell.Text:Show()
    SetPulse(cell, col.loading)
    if col.loading then
        cell.Text:SetText(("?/%d"):format(C_QuestLog.GetMaxNumQuestsCanAccept()))
        cell.Text:SetTextColor(1, 1, 1)
        cell.tip2 = "Loading their quest log..."
        return
    end
    cell.Text:SetTextColor(0.5, 0.5, 0.5)
    if not col.data then
        cell.Text:SetText(col.online and "-" or "offline")
        cell.tip2 = col.online and "No QuestTrackToggle data, so their total isn't known." or "Offline"
        return
    end
    local count, limit = #col.data.order, C_QuestLog.GetMaxNumQuestsCanAccept()
    cell.Text:SetText(("%d/%d"):format(count, limit))
    cell.tip2 = ("%d of %d quests in their log"):format(count, limit)
    if col.me then
        cell.tip2 = ("%d of %d quests in your log"):format(count, limit)
    end
    if not col.online then
        cell.tip3 = "Offline, so this is their last known total."
    elseif count >= limit then
        cell.Text:SetTextColor(1, 0.2, 0.2)
        cell.tip3 = "Quest log is full."
    else
        cell.Text:SetTextColor(1, 1, 1)
    end
end

local function StatusText(cols)
    if #cols == 1 then
        return "Not in a party."
    end
    local loading, missing = {}, {}
    for i = 2, #cols do
        if cols[i].loading then
            loading[#loading + 1] = cols[i].name
        elseif not cols[i].data then
            missing[#missing + 1] = cols[i].name
        end
    end
    if #loading > 0 then
        return "Loading quest log from " .. table.concat(loading, ", ") .. "..."
    end
    if #missing == 0 then
        return "Showing everyone's quest log."
    end
    return "No quest log from " .. table.concat(missing, ", ") .. " (needs QuestTrackToggle)."
end

function UpdateWindow()
    if not (window and window:IsShown()) then
        return
    end
    local cols = Columns()
    local zones = BuildZones(cols)
    local contentWidth = TITLE_WIDTH + #cols * COL_WIDTH
    window:SetWidth(PAD * 2 + contentWidth + SCROLLBAR_WIDTH)

    for j, col in ipairs(cols) do
        local column = GetColumn(j)
        column:SetPoint("TOPLEFT", PAD + TITLE_WIDTH + (j - 1) * COL_WIDTH, -(PAD + 22))
        local first, last = col.name:match("^(%S+)%s+(.+)$")
        if col.me or not first then
            first, last = "", col.me and "You" or col.name
        end
        column.First:SetText(first)
        column.Last:SetText(last)
        column.First:SetTextColor(col.color.r, col.color.g, col.color.b)
        column.Last:SetTextColor(col.color.r, col.color.g, col.color.b)
        column.tip, column.tipColor = col.name, col.color
        column.tip2 = not col.online and "Offline" or col.loading and "Loading their quest log..." or (not col.me and not col.data and "No QuestTrackToggle data yet") or nil
        column:Show()
    end
    for j = #cols + 1, #window.columns do
        window.columns[j]:Hide()
    end

    for _, row in ipairs(window.rows) do
        row.Glow:Hide()
    end

    local i, y = 0, 0
    for _, zone in ipairs(zones) do
        local collapsed = IsZoneCollapsed(zone.name)
        if i > 0 then
            y = y + ZONE_GAP
        end
        i = i + 1
        local row = GetRow(i)
        row:SetPoint("TOPLEFT", 0, -y)
        row:SetWidth(contentWidth)
        y = y + ROW_HEIGHT
        row.Bg:SetColorTexture(0.35, 0.45, 0.65, 0.5)
        row.Bg:Show()
        row.Header.zone, row.Header.tip = zone, zone.name
        row.Header.Icon:SetTexture(collapsed and "Interface\\Buttons\\UI-PlusButton-Up" or "Interface\\Buttons\\UI-MinusButton-Up")
        row.Header.Text:SetText(("%s (%d)"):format(zone.name, #zone.quests))
        row.Header:Show()
        row.TitleHit:Hide()
        for j, col in ipairs(cols) do
            local cell = GetCell(row, j)
            SetCountCell(cell, col, zone)
            cell:Show()
        end
        for j = #cols + 1, #row.cells do
            row.cells[j]:Hide()
        end
        row:Show()

        for _, q in ipairs(collapsed and {} or zone.quests) do
            i = i + 1
            row = GetRow(i)
            row:SetPoint("TOPLEFT", 0, -y)
            row:SetWidth(contentWidth)
            y = y + ROW_HEIGHT
            row.Bg:SetColorTexture(0.35, 0.45, 0.65, 0.25)
            row.Bg:Show()
            row.questID, row.title = q.id, q.title
            row.Header:Hide()
            local level = q.level and q.level > 0 and q.level
            row.Text:SetText(level and ("[%d] %s"):format(level, q.title) or q.title)
            local color = level and GetQuestDifficultyColor(level)
            if color then
                row.Text:SetTextColor(color.r, color.g, color.b)
            else
                row.Text:SetTextColor(1, 1, 1)
            end
            row.TitleHit.tip, row.TitleHit.tip2 = q.title, zone.name
            row.TitleHit.tip3 = level and ("Level " .. level) or nil
            row.TitleHit:Show()
            for j, col in ipairs(cols) do
                local cell = GetCell(row, j)
                SetCell(cell, col, q.id)
                cell:Show()
            end
            for j = #cols + 1, #row.cells do
                row.cells[j]:Hide()
            end
            row:Show()
        end
    end
    for j = i + 1, #window.rows do
        window.rows[j]:Hide()
    end

    for j, col in ipairs(cols) do
        local cell = GetCell(window.Total, j)
        SetTotalCell(cell, col)
        cell:Show()
    end
    for j = #cols + 1, #window.Total.cells do
        window.Total.cells[j]:Hide()
    end

    window.Content:SetSize(contentWidth, math.max(1, y))
    local listHeight = math.min(MAX_LIST_HEIGHT, math.max(MIN_ROWS * ROW_HEIGHT, y))
    window:SetHeight(HEADER_HEIGHT + listHeight + TOTAL_HEIGHT + PAD + 22)
    window.Status:SetText(i == 0 and "No quests." or StatusText(cols))

    local owner = GameTooltip:IsShown() and GameTooltip:GetOwner()
    if owner and owner.qttParty and owner:IsVisible() and owner:IsMouseOver() then
        owner:GetScript("OnEnter")(owner)
    end
end

local shifting = false

local function ShiftList()
    if shifting then
        return
    end
    for i = 1, QuestScrollFrame:GetNumPoints() do
        local point, relativeTo, relativePoint, x, y = QuestScrollFrame:GetPoint(i)
        if point == "TOPLEFT" then
            shifting = true
            QuestScrollFrame:SetPoint(point, relativeTo, relativePoint, x, y - STRIP_HEIGHT)
            shifting = false
            return
        end
    end
end

local function SetupOpenButton()
    if openButton or not (QuestMapFrame and QuestMapFrame.QuestsFrame and QuestScrollFrame) then
        return
    end
    ShiftList()
    -- Blizzard re-anchors the list on layout changes; only a fresh TOPLEFT needs shifting again.
    hooksecurefunc(QuestScrollFrame, "SetPoint", function(_, point)
        if point == "TOPLEFT" then
            ShiftList()
        end
    end)
    openButton = CreateFrame("Button", "QuestTrackTogglePartyButton", QuestMapFrame.QuestsFrame, "UIPanelButtonTemplate")
    openButton:SetSize(OPEN_WIDTH, OPEN_HEIGHT)
    openButton:SetText("Party")
    openButton:SetPoint("TOPRIGHT", QuestMapFrame.QuestsFrame, "TOPRIGHT", 0, -(STRIP_HEIGHT - OPEN_HEIGHT) / 2)
    openButton:SetFrameLevel(QuestScrollFrame:GetFrameLevel() + 10)
    openButton:SetScript("OnClick", function()
        ns.TogglePartyWindow()
    end)
    openButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Party Quests")
        GameTooltip:AddLine("Everyone's quests in one list. Right-click a quest or zone to share or request.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    openButton:SetScript("OnLeave", GameTooltip_Hide)
end

ns.TogglePartyWindow = function()
    if not window then
        window = CreateWindow()
    end
    window:SetShown(not window:IsShown())
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
events:RegisterEvent("QUEST_LOG_UPDATE")
events:RegisterEvent("UNIT_QUEST_LOG_CHANGED")
events:RegisterEvent("UNIT_CONNECTION")
events:RegisterEvent("CHAT_MSG_ADDON")
events:RegisterEvent("QUEST_DETAIL")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("QUEST_ACCEPTED")
events:SetScript("OnEvent", function(_, event, ...)
    if event == "CHAT_MSG_ADDON" then
        OnAddonMessage(...)
        return
    elseif event == "QUEST_DETAIL" then
        OnQuestOffered()
        return
    elseif event == "PLAYER_REGEN_ENABLED" then
        ShowNextOffer()
        return
    elseif event == "QUEST_ACCEPTED" then
        OnQuestAccepted(...)
    end
    if event == "PLAYER_LOGIN" then
        C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
        SetupOpenButton()
    elseif event == "ADDON_LOADED" then
        SetupOpenButton()
    elseif event == "PLAYER_ENTERING_WORLD" then
        if IsInGroup() then
            WatchForLogs()
            ScheduleSnapshot(true)
            C_Timer.After(SYNC_DELAY, SayHello)
        end
    elseif event == "GROUP_ROSTER_UPDATE" then
        PruneMembers()
        if IsInGroup() then
            WatchForLogs()
            ScheduleSnapshot(true)
        end
    elseif event == "UNIT_CONNECTION" then
        WatchForLogs()
    elseif event == "QUEST_LOG_UPDATE" then
        if IsInGroup() then
            ScheduleSnapshot(false)
        end
    end
    QueueUpdate()
end)
