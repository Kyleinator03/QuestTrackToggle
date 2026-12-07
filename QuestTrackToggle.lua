local ADDON_NAME = ...

local MAX_WATCHES = (Constants and Constants.QuestWatchConsts and Constants.QuestWatchConsts.MAX_QUEST_WATCHES) or 25
local MANUAL_WATCH = Enum and Enum.QuestWatchType and Enum.QuestWatchType.Manual
local ALL_ROW_WIDTH, ALL_ROW_HEIGHT = 289, 22
local MINUS_ATLAS, PLUS_ATLAS = "common-button-list-minus", "common-button-list-plus"
local BOX_ATLAS, CHECK_ATLAS = "QuestLog-icon-ticksquare", "QuestLog-icon-checkmark-yellow"
local ICON_RIGHT_OFFSET, BOX_GAP = 8, 6
local ABANDON_ATLAS, ABANDON_TEXTURE = "common-icon-redx", "Interface\\RaidFrame\\ReadyCheck-NotReady"
local ABANDON_POPUP, POPUP_LIST_MAX = "QUESTTRACKTOGGLE_ABANDON_ZONE", 10
local SHARE_TEXTURE = "Interface\\GossipFrame\\AvailableQuestIcon"
local QUICK_WAIT, ANSWER_WAIT, RETRY_WAIT, MAX_TRIES = 3, 60, 5, 3

local allRow, sharing, pushPatterns
local RefreshZoneBoxes

local function Print(msg)
    print("|cff33ff99QuestTrackToggle|r: " .. msg)
end

local function NumLogEntries()
    if C_QuestLog.GetNumQuestLogEntries then
        return (C_QuestLog.GetNumQuestLogEntries())
    end
    return (GetNumQuestLogEntries())
end

local function HasAtlas(atlas)
    return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas) ~= nil
end

local function IsQuestEntry(info)
    return info and not info.isHeader and not info.isHidden and info.questID and info.questID ~= 0
end

local function TrackedQuestIDs()
    local ids = {}
    for i = 1, C_QuestLog.GetNumQuestWatches() do
        local id = C_QuestLog.GetQuestIDForQuestWatchIndex(i)
        if id then
            ids[#ids + 1] = id
        end
    end
    return ids
end

local function LogQuestIDs()
    local ids, inLog = {}, {}
    for i = 1, NumLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if IsQuestEntry(info) then
            ids[#ids + 1] = info.questID
            inLog[info.questID] = true
        end
    end
    return ids, inLog
end

local function ZoneQuests(headerIndex)
    local quests = {}
    for i = headerIndex + 1, NumLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if not info or info.isHeader then
            break
        end
        if IsQuestEntry(info) then
            quests[#quests + 1] = info
        end
    end
    return quests
end

local function ZoneQuestIDs(headerIndex)
    local ids = {}
    for _, info in ipairs(ZoneQuests(headerIndex)) do
        ids[#ids + 1] = info.questID
    end
    return ids
end

local function IsTracked(id)
    return C_QuestLog.GetQuestWatchType(id) ~= nil
end

local function CountTracked(ids)
    local n = 0
    for _, id in ipairs(ids) do
        if IsTracked(id) then
            n = n + 1
        end
    end
    return n
end

local function AddWatches(ids)
    local count = C_QuestLog.GetNumQuestWatches()
    for _, id in ipairs(ids) do
        if count >= MAX_WATCHES then
            break
        end
        if not IsTracked(id) then
            C_QuestLog.AddQuestWatch(id, MANUAL_WATCH)
            if IsTracked(id) then
                count = count + 1
            end
        end
    end
    return count
end

local function UntrackAll()
    local ids = TrackedQuestIDs()
    QuestTrackToggleDB.saved = ids
    for _, id in ipairs(ids) do
        C_QuestLog.RemoveQuestWatch(id)
    end
    Print(("Untracked %d quest%s."):format(#ids, #ids == 1 and "" or "s"))
end

local function TrackAll()
    local logIDs, inLog = LogQuestIDs()
    local ordered = {}
    for _, id in ipairs(QuestTrackToggleDB.saved or {}) do
        if inLog[id] then
            ordered[#ordered + 1] = id
        end
    end
    for _, id in ipairs(logIDs) do
        ordered[#ordered + 1] = id
    end

    local count = AddWatches(ordered)
    if count < #logIDs then
        Print(("Tracked %d of %d (the tracker holds at most %d)."):format(count, #logIDs, MAX_WATCHES))
    end
end

local function Toggle()
    if C_QuestLog.GetNumQuestWatches() > 0 then
        UntrackAll()
    else
        TrackAll()
    end
end

local function ToggleZone(headerIndex, zoneName)
    local ids = ZoneQuestIDs(headerIndex)
    if #ids > 0 and CountTracked(ids) == #ids then
        for _, id in ipairs(ids) do
            C_QuestLog.RemoveQuestWatch(id)
        end
        return
    end

    AddWatches(ids)
    local tracked = CountTracked(ids)
    if tracked < #ids then
        Print(("Tracked %d of %d in %s (the tracker holds at most %d)."):format(tracked, #ids, zoneName or "this zone", MAX_WATCHES))
    end
end

local function CreateCheckbox(parent)
    local box = CreateFrame("Button", nil, parent)
    box:SetSize(14, 14)

    local bg = box:CreateTexture(nil, "BACKGROUND")
    bg:SetAtlas(BOX_ATLAS)
    bg:SetAllPoints()
    box:SetHighlightAtlas(BOX_ATLAS)

    box.Check = box:CreateTexture(nil, "ARTWORK")
    box.Check:SetAtlas(CHECK_ATLAS, true)
    box.Check:SetPoint("CENTER")

    box:SetScript("OnLeave", GameTooltip_Hide)
    return box
end

local function CanAbandon(id)
    if C_QuestLog.CanAbandonQuest then
        return C_QuestLog.CanAbandonQuest(id)
    end
    return true
end

local function AbandonableZoneQuests(headerIndex)
    local quests = {}
    for _, info in ipairs(ZoneQuests(headerIndex)) do
        if CanAbandon(info.questID) then
            quests[#quests + 1] = info
        end
    end
    return quests
end

local function IsComplete(id)
    return C_QuestLog.IsComplete ~= nil and C_QuestLog.IsComplete(id) == true
end

local function IsGrey(info)
    local level = info.difficultyLevel or info.level
    local trivial = QuestDifficultyColors and QuestDifficultyColors.trivial
    if not level or level == 0 or not trivial then
        return false
    end
    local color = GetQuestDifficultyColor(level, info.isScaling, info.questID)
    return color == trivial or (color ~= nil and color.font == trivial.font)
end

local function GreyQuests()
    local quests = {}
    for i = 1, NumLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if IsQuestEntry(info) and IsGrey(info) and CanAbandon(info.questID) and not IsComplete(info.questID) then
            quests[#quests + 1] = info
        end
    end
    return quests
end

local function DescribeQuests(n, data)
    return ("%d %squest%s%s"):format(n, data.kind and (data.kind .. " ") or "", n == 1 and "" or "s", data.zone and (" in " .. data.zone) or "")
end

local function IsInLog(id)
    if C_QuestLog.GetLogIndexForQuestID then
        return C_QuestLog.GetLogIndexForQuestID(id) ~= nil
    end
    local _, inLog = LogQuestIDs()
    return inLog[id] == true
end

local function AbandonQuests(data)
    local selected = C_QuestLog.GetSelectedQuest and C_QuestLog.GetSelectedQuest()
    local attempted = {}
    for _, id in ipairs(data.ids) do
        if IsInLog(id) and CanAbandon(id) then
            C_QuestLog.SetSelectedQuest(id)
            C_QuestLog.SetAbandonQuest()
            C_QuestLog.AbandonQuest()
            attempted[#attempted + 1] = id
        end
    end
    if selected and selected ~= 0 and IsInLog(selected) then
        C_QuestLog.SetSelectedQuest(selected)
    end

    -- Abandons are confirmed by the server, so count what's left once it has answered.
    C_Timer.After(1, function()
        local left = 0
        for _, id in ipairs(attempted) do
            if IsInLog(id) then
                left = left + 1
            end
        end
        local done = #attempted - left
        if left > 0 then
            Print(("Abandoned %d of %s."):format(done, DescribeQuests(#attempted, data)))
        else
            Print(("Abandoned %s."):format(DescribeQuests(done, data)))
        end
    end)
end

StaticPopupDialogs[ABANDON_POPUP] = {
    text = "%s",
    button1 = YES,
    button2 = NO,
    OnAccept = function(_, data)
        AbandonQuests(data)
    end,
    showAlert = true,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

local function ConfirmAbandon(quests, data)
    if #quests == 0 then
        return
    end

    local lines, ids = {}, {}
    for i, info in ipairs(quests) do
        ids[i] = info.questID
        if i <= POPUP_LIST_MAX then
            lines[#lines + 1] = info.title or ("Quest " .. info.questID)
        end
    end
    if #quests > POPUP_LIST_MAX then
        lines[#lines + 1] = ("...and %d more"):format(#quests - POPUP_LIST_MAX)
    end

    data.ids = ids
    local text = ("Abandon %s?\n\n%s"):format(DescribeQuests(#quests, data), table.concat(lines, "\n"))
    StaticPopup_Show(ABANDON_POPUP, text, nil, data)
end

local function ConfirmAbandonZone(headerIndex, zone)
    ConfirmAbandon(AbandonableZoneQuests(headerIndex), { zone = zone })
end

local function ConfirmAbandonGrey()
    local quests = GreyQuests()
    if #quests == 0 then
        Print("No grey quests to abandon.")
        return
    end
    ConfirmAbandon(quests, { kind = "grey" })
end

local function SetAbandonArt(texture, grey)
    if HasAtlas(ABANDON_ATLAS) then
        texture:SetAtlas(ABANDON_ATLAS)
    else
        texture:SetTexture(ABANDON_TEXTURE)
    end
    texture:SetDesaturated(grey == true)
    texture:SetAllPoints()
end

local function CreateAbandonButton(parent, grey)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(14, 14)
    SetAbandonArt(button:CreateTexture(nil, "ARTWORK"), grey)
    local highlight = button:CreateTexture(nil, "HIGHLIGHT")
    SetAbandonArt(highlight, grey)
    highlight:SetBlendMode("ADD")
    highlight:SetAlpha(0.5)
    button:SetScript("OnLeave", GameTooltip_Hide)
    return button
end

local function AbandonOnClick(self)
    local header = self:GetParent()
    ConfirmAbandonZone(header.questLogIndex, header.ButtonText:GetText() or "this zone")
end

local function AbandonOnEnter(self)
    local header = self:GetParent()
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(("Abandon all quests in %s"):format(header.ButtonText:GetText() or "this zone"), 1, 0.2, 0.2)
    GameTooltip:AddLine("Asks for confirmation first.", 1, 1, 1)
    GameTooltip:Show()
end

local function PartyUnits()
    local units = {}
    for i = 1, GetNumSubgroupMembers() do
        local unit = "party" .. i
        if UnitExists(unit) and UnitIsConnected(unit) then
            units[#units + 1] = unit
        end
    end
    return units
end

local function MissingNames(id, units)
    local names = {}
    for _, unit in ipairs(units) do
        if not C_QuestLog.IsUnitOnQuest(unit, id) then
            names[#names + 1] = (UnitName(unit))
        end
    end
    return names
end

local function ShareableZoneQuests(headerIndex)
    local quests = {}
    local units = PartyUnits()
    if #units == 0 or not C_QuestLog.IsPushableQuest then
        return quests
    end
    for _, info in ipairs(ZoneQuests(headerIndex)) do
        if C_QuestLog.IsPushableQuest(info.questID) and #MissingNames(info.questID, units) > 0 then
            quests[#quests + 1] = info
        end
    end
    return quests
end

local function PushQuest(id)
    local selected = C_QuestLog.GetSelectedQuest and C_QuestLog.GetSelectedQuest()
    C_QuestLog.SetSelectedQuest(id)
    QuestLogPushQuest()
    if selected and selected ~= 0 and selected ~= id and IsInLog(selected) then
        C_QuestLog.SetSelectedQuest(selected)
    end
end

local function RefreshShareTooltip()
    local owner = GameTooltip:IsShown() and GameTooltip:GetOwner()
    if owner and owner.isShareButton and owner:IsShown() and owner:IsMouseOver() then
        owner:GetScript("OnEnter")(owner)
    end
end

local function ShareChanged()
    RefreshZoneBoxes()
    RefreshShareTooltip()
end

local function FinishSharing(reason)
    local s = sharing
    sharing = nil
    if reason then
        Print(("Stopped sharing %s quests (%s). Shared %d of %d."):format(s.zone, reason, s.shared, s.total))
    else
        local extras = {}
        if s.declined > 0 then
            extras[#extras + 1] = ("%d declined"):format(s.declined)
        end
        if s.skipped > 0 then
            extras[#extras + 1] = ("%d skipped"):format(s.skipped)
        end
        if s.alreadyHad > 0 then
            extras[#extras + 1] = ("%d already had"):format(s.alreadyHad)
        end
        local suffix = #extras > 0 and (" (" .. table.concat(extras, ", ") .. ")") or ""
        Print(("Shared %d of %d %s quest%s%s."):format(s.shared, s.total, s.zone, s.total == 1 and "" or "s", suffix))
    end
    ShareChanged()
end

local function SettleCurrent(s)
    local entry = s.current
    s.current = nil
    if not entry then
        return
    end
    if entry.busy and entry.tries < MAX_TRIES then
        entry.retryAt = GetTime() + RETRY_WAIT
        s.queue[#s.queue + 1] = entry
        return
    end
    s.done = s.done + 1
    if entry.accepted then
        s.shared = s.shared + 1
    elseif entry.declined then
        s.declined = s.declined + 1
    else
        s.skipped = s.skipped + 1
    end
end

local AdvanceSharing

local function WaitFor(s, seconds, onlyIfIdle)
    local step = s.step
    C_Timer.After(seconds, function()
        if sharing == s and s.step == step and not (onlyIfIdle and next(s.pending)) then
            AdvanceSharing()
        end
    end)
end

function AdvanceSharing()
    local s = sharing
    SettleCurrent(s)

    local units = PartyUnits()
    local entry, missing
    while #s.queue > 0 do
        entry = table.remove(s.queue, 1)
        missing = IsInLog(entry.id) and MissingNames(entry.id, units) or {}
        if #missing > 0 then
            break
        end
        s.done = s.done + 1
        if entry.accepted then
            s.shared = s.shared + 1
        else
            s.alreadyHad = s.alreadyHad + 1
        end
        entry = nil
    end
    if not entry then
        FinishSharing()
        return
    end
    local delay = (entry.retryAt or 0) - GetTime()
    if delay > 0 then
        table.insert(s.queue, 1, entry)
        s.step = s.step + 1
        WaitFor(s, delay, false)
        ShareChanged()
        return
    end

    entry.tries = entry.tries + 1
    entry.busy = false
    s.current = entry
    s.expected = missing
    s.answered, s.pending = {}, {}
    s.step = s.step + 1
    PushQuest(entry.id)
    WaitFor(s, QUICK_WAIT, true)
    WaitFor(s, ANSWER_WAIT, false)
    ShareChanged()
end

local function StartSharing(headerIndex, zone)
    local quests = ShareableZoneQuests(headerIndex)
    if #quests == 0 then
        return
    end
    local queue = {}
    for i, info in ipairs(quests) do
        queue[i] = { id = info.questID, title = info.title or ("Quest " .. info.questID), tries = 0 }
    end
    sharing = {
        zone = zone, queue = queue, total = #queue, step = 0,
        done = 0, shared = 0, declined = 0, skipped = 0, alreadyHad = 0,
    }
    AdvanceSharing()
end

local function BuildPushPatterns()
    pushPatterns = {}
    for key, fmt in pairs(_G) do
        local kind = type(key) == "string" and type(fmt) == "string" and key:match("^ERR_QUEST_PUSH_(.+)_S$")
        if kind then
            local pattern = fmt:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%s", "(.+)")
            pushPatterns[#pushPatterns + 1] = { kind = kind, pattern = "^" .. pattern .. "$" }
        end
    end
end

local function AllAnswered(s)
    for _, name in ipairs(s.expected) do
        if not s.answered[name] then
            return false
        end
    end
    return true
end

local function OnPushReply(kind, name)
    local s, entry = sharing, sharing.current
    s.answered[name] = true
    if kind == "SUCCESS" then
        s.pending[name] = true
    else
        s.pending[name] = nil
        if kind == "ACCEPTED" then
            entry.accepted = true
        elseif kind == "DECLINED" then
            entry.declined = true
        elseif kind == "BUSY" then
            entry.busy = true
            local plan = entry.tries < MAX_TRIES and "will retry" or "giving up on"
            Print(("%s was busy, %s %s."):format(name, plan, entry.title))
        end
    end

    if not next(s.pending) and AllAnswered(s) then
        AdvanceSharing()
    else
        ShareChanged()
    end
end

local function OnSystemMessage(msg)
    if not (sharing and sharing.current and msg) then
        return
    end
    if not pushPatterns then
        BuildPushPatterns()
    end
    for _, p in ipairs(pushPatterns) do
        local name = msg:match(p.pattern)
        if name then
            OnPushReply(p.kind, name:match("^[^-]+") or name)
            return
        end
    end
end

local function ShareOnClick(self)
    local header = self:GetParent()
    local zone = header.ButtonText:GetText() or "this zone"
    if sharing then
        if sharing.zone == zone then
            FinishSharing("cancelled")
        end
        return
    end
    StartSharing(header.questLogIndex, zone)
end

local function ShareOnEnter(self)
    local zone = self:GetParent().ButtonText:GetText() or "this zone"
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if sharing and sharing.zone == zone then
        GameTooltip:SetText(("Sharing %s quests (%d/%d)"):format(zone, sharing.done, sharing.total))
        if sharing.current then
            GameTooltip:AddLine("Now: " .. sharing.current.title, 1, 1, 1)
        end
        local waiting = {}
        for name in pairs(sharing.pending) do
            waiting[#waiting + 1] = name
        end
        if #waiting > 0 then
            table.sort(waiting)
            GameTooltip:AddLine("Waiting on: " .. table.concat(waiting, ", "), 1, 1, 1)
        end
        GameTooltip:AddLine("Click to cancel.", 0.6, 0.6, 0.6)
    elseif sharing then
        GameTooltip:SetText(("Already sharing %s quests."):format(sharing.zone), 0.6, 0.6, 0.6)
    else
        GameTooltip:SetText(("Share %d quest%s in %s your party is missing"):format(self.count, self.count == 1 and "" or "s", zone))
        GameTooltip:AddLine("Sends one at a time, waiting for everyone to answer.", 1, 1, 1)
    end
    GameTooltip:Show()
end

local function CreateShareButton(parent)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(14, 14)
    button.isShareButton = true

    button.Icon = button:CreateTexture(nil, "ARTWORK")
    button.Icon:SetTexture(SHARE_TEXTURE)
    button.Icon:SetAllPoints()
    local highlight = button:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetTexture(SHARE_TEXTURE)
    highlight:SetAllPoints()
    highlight:SetBlendMode("ADD")
    highlight:SetAlpha(0.5)

    button.Counter = button:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    button.Counter:SetPoint("RIGHT")

    button:SetScript("OnClick", ShareOnClick)
    button:SetScript("OnEnter", ShareOnEnter)
    button:SetScript("OnLeave", GameTooltip_Hide)
    return button
end

local function UpdateShareButton(header)
    local button = header.QuestTrackToggleShare
    local zone = header.ButtonText:GetText()
    if sharing and sharing.zone == zone then
        button.Icon:Hide()
        button.Counter:SetText(("%d/%d"):format(sharing.done, sharing.total))
        button.Counter:Show()
        button:SetWidth(math.max(14, button.Counter:GetStringWidth()))
        button:SetAlpha(1)
        button:Show()
        return
    end
    button.Counter:Hide()
    button.Icon:Show()
    button:SetWidth(14)
    button.count = #ShareableZoneQuests(header.questLogIndex)
    button:SetShown(button.count > 0)
    button:SetAlpha(sharing and 0.4 or 1)
end

local function IsZoneHeader(frame)
    return frame.ButtonText and frame.CollapseButton and frame.questLogIndex and frame:IsShown()
end

local function ZoneBoxOnClick(self)
    local header = self:GetParent()
    ToggleZone(header.questLogIndex, header.ButtonText:GetText())
end

local function ZoneBoxOnEnter(self)
    local header = self:GetParent()
    local zone = header.ButtonText:GetText() or "this zone"
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText((self.Check:IsShown() and "Untrack all quests in %s" or "Track all quests in %s"):format(zone))
    GameTooltip:Show()
end

local function AlignAllBox(header, box)
    if not allRow or allRow.boxAligned then
        return
    end
    local boxRight, headerRight = box:GetRight(), header:GetRight()
    if boxRight and headerRight then
        allRow.Box:ClearAllPoints()
        allRow.Box:SetPoint("RIGHT", allRow, "RIGHT", boxRight - headerRight, 0)
        allRow.boxAligned = true
    end
end

function RefreshZoneBoxes()
    if not QuestScrollFrame then
        return
    end
    for _, header in ipairs({ QuestScrollFrame.Contents:GetChildren() }) do
        if IsZoneHeader(header) then
            local box = header.QuestTrackToggleBox
            if not box then
                box = CreateCheckbox(header)
                box:SetPoint("RIGHT", header.CollapseButton, "LEFT", -BOX_GAP, 0)
                box:SetScript("OnClick", ZoneBoxOnClick)
                box:SetScript("OnEnter", ZoneBoxOnEnter)
                header.QuestTrackToggleBox = box

                local abandon = CreateAbandonButton(header)
                abandon:SetPoint("RIGHT", box, "LEFT", -BOX_GAP, 0)
                abandon:SetScript("OnClick", AbandonOnClick)
                abandon:SetScript("OnEnter", AbandonOnEnter)
                header.QuestTrackToggleAbandon = abandon

                local share = CreateShareButton(header)
                share:SetPoint("RIGHT", abandon, "LEFT", -BOX_GAP, 0)
                header.QuestTrackToggleShare = share
            end
            UpdateShareButton(header)
            header.QuestTrackToggleAbandon:SetShown(#AbandonableZoneQuests(header.questLogIndex) > 0)
            local ids = ZoneQuestIDs(header.questLogIndex)
            box:SetShown(#ids > 0)
            box.Check:SetShown(#ids > 0 and CountTracked(ids) == #ids)
            AlignAllBox(header, box)
        end
    end
end

local function AnyHeaderExpanded()
    for i = 1, NumLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if info and info.isHeader and not info.isCollapsed then
            return true
        end
    end
    return false
end

local function FindZoneHeader()
    for _, child in ipairs({ QuestScrollFrame.Contents:GetChildren() }) do
        if IsZoneHeader(child) then
            return child
        end
    end
end

local function MatchZoneHeader()
    local header = FindZoneHeader()
    if not header then
        return false
    end
    allRow:SetWidth(header:GetWidth())
    allRow.leftPadding = header.leftPadding
    allRow.topPadding = header.topPadding
    allRow.matched = true
    return true
end

local function UpdateAllRow()
    if not allRow then
        return
    end

    local relayout = false
    local searching = (QuestScrollFrame.SearchBox:GetText() or "") ~= ""
    if allRow:IsShown() == searching then
        allRow:SetShown(not searching)
        relayout = true
    end
    if not allRow.matched and MatchZoneHeader() then
        relayout = true
    end

    local icon = allRow.Icon
    if AnyHeaderExpanded() then
        icon:SetAtlas(MINUS_ATLAS, true)
    elseif HasAtlas(PLUS_ATLAS) then
        icon:SetAtlas(PLUS_ATLAS, true)
    else
        icon:SetTexture("Interface\\Buttons\\UI-PlusButton-Up")
        icon:SetSize(16, 16)
    end

    allRow.Box.Check:SetShown(C_QuestLog.GetNumQuestWatches() > 0)
    allRow.Grey.count = #GreyQuests()
    allRow.Grey:SetShown(allRow.Grey.count > 0)

    if relayout then
        QuestScrollFrame.Contents:Layout()
    end
end

local function Refresh()
    UpdateAllRow()
    RefreshZoneBoxes()
end

local function CollapseAll()
    CollapseQuestHeader(0)
    UpdateAllRow()
end

local function ExpandAll()
    ExpandQuestHeader(0)
    UpdateAllRow()
end

local function ToggleCollapse()
    if AnyHeaderExpanded() then
        CollapseAll()
    else
        ExpandAll()
    end
end

local function AllBoxOnEnter(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if C_QuestLog.GetNumQuestWatches() > 0 then
        GameTooltip:SetText("Untrack all quests")
        GameTooltip:AddLine("Remembers what you had tracked.", 1, 1, 1)
    else
        GameTooltip:SetText("Track all quests")
        GameTooltip:AddLine("Restores your saved picks first, then fills in the rest.", 1, 1, 1)
    end
    GameTooltip:Show()
end

local function GreyOnEnter(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(("Abandon all grey quests (%d)"):format(self.count or 0), 0.6, 0.6, 0.6)
    GameTooltip:AddLine("Skips completed quests. Asks for confirmation first.", 1, 1, 1)
    GameTooltip:Show()
end

local function Setup()
    if allRow or not (QuestScrollFrame and QuestScrollFrame.Contents and QuestScrollFrame.SearchBox) then
        return
    end

    allRow = CreateFrame("Button", "QuestTrackToggleAllRow", QuestScrollFrame.Contents)
    allRow:SetSize(ALL_ROW_WIDTH, ALL_ROW_HEIGHT)
    -- Blizzard numbers its list rows from 1 on every refresh, so 0 always sorts first.
    allRow.layoutIndex = 0

    local bg = allRow:CreateTexture(nil, "BACKGROUND")
    bg:SetAtlas("common-button-list-collapseExpand")
    bg:SetAllPoints()
    allRow:SetHighlightAtlas("common-button-list-collapseExpand", "ADD")

    allRow.Icon = allRow:CreateTexture(nil, "ARTWORK")
    allRow.Icon:SetPoint("RIGHT", -ICON_RIGHT_OFFSET, 0)

    local text = allRow:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    text:SetPoint("LEFT", 8, 0)
    text:SetText("All")

    allRow.Box = CreateCheckbox(allRow)
    allRow.Box:SetPoint("RIGHT", -(ICON_RIGHT_OFFSET + 13 + BOX_GAP), 0)
    allRow.Box:SetScript("OnClick", Toggle)
    allRow.Box:SetScript("OnEnter", AllBoxOnEnter)

    allRow.Grey = CreateAbandonButton(allRow, true)
    allRow.Grey:SetPoint("RIGHT", allRow.Box, "LEFT", -BOX_GAP, 0)
    allRow.Grey:SetScript("OnClick", ConfirmAbandonGrey)
    allRow.Grey:SetScript("OnEnter", GreyOnEnter)

    allRow:SetScript("OnClick", ToggleCollapse)
    QuestScrollFrame.SearchBox:HookScript("OnTextChanged", UpdateAllRow)
    hooksecurefunc(QuestScrollFrame.Contents, "Layout", RefreshZoneBoxes)

    UpdateAllRow()
    QuestScrollFrame.Contents:Layout()
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("QUEST_WATCH_LIST_CHANGED")
events:RegisterEvent("QUEST_LOG_UPDATE")
events:RegisterEvent("PLAYER_LEVEL_UP")
events:RegisterEvent("CHAT_MSG_SYSTEM")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
events:RegisterEvent("UNIT_QUEST_LOG_CHANGED")
events:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 == ADDON_NAME then
            QuestTrackToggleDB = QuestTrackToggleDB or {}
        end
        Setup()
    elseif event == "PLAYER_LOGIN" then
        Setup()
    elseif event == "CHAT_MSG_SYSTEM" then
        OnSystemMessage(arg1)
    elseif event == "GROUP_ROSTER_UPDATE" and sharing and not IsInGroup() then
        FinishSharing("left the group")
    else
        Refresh()
    end
end)

SLASH_QUESTTRACKTOGGLE1 = "/qtt"
SlashCmdList.QUESTTRACKTOGGLE = function(msg)
    msg = strlower(strtrim(msg or ""))
    if msg == "collapse" then
        CollapseAll()
    elseif msg == "expand" then
        ExpandAll()
    elseif msg == "grey" or msg == "gray" then
        ConfirmAbandonGrey()
    else
        Toggle()
    end
end
