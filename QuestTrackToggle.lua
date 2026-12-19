local ADDON_NAME, ns = ...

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
    local function Check(lastTry)
        local gone = {}
        for _, id in ipairs(attempted) do
            if not IsInLog(id) then
                gone[#gone + 1] = id
            end
        end
        if #gone < #attempted and not lastTry then
            C_Timer.After(2, function()
                Check(true)
            end)
            return
        end
        if #gone < #attempted then
            Print(("Abandoned %d of %s."):format(#gone, DescribeQuests(#attempted, data)))
        else
            Print(("Abandoned %s."):format(DescribeQuests(#gone, data)))
        end
        if data.onAbandoned and #gone > 0 then
            data.onAbandoned(gone, data.zone)
        end
    end
    C_Timer.After(1, function()
        Check(false)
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

local function ListQuests(quests)
    local lines, ids = {}, {}
    for i, info in ipairs(quests) do
        ids[i] = info.questID
        if i <= POPUP_LIST_MAX then
            local title = info.title or ("Quest " .. info.questID)
            lines[#lines + 1] = IsComplete(info.questID) and title .. " |cff4dff4d(ready to turn in)|r" or title
        end
    end
    if #quests > POPUP_LIST_MAX then
        lines[#lines + 1] = ("...and %d more"):format(#quests - POPUP_LIST_MAX)
    end
    return table.concat(lines, "\n"), ids
end

local function ConfirmAbandon(quests, data)
    if #quests == 0 then
        return
    end

    local list, ids = ListQuests(quests)
    data.ids = ids
    local text = ("Abandon %s?\n\n%s"):format(DescribeQuests(#quests, data), list)
    local popup = StaticPopup_Show(ABANDON_POPUP, text, nil, data)
    if popup then
        popup:Raise()
    end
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

local READY_CHECK = "Interface\\RaidFrame\\ReadyCheck-"
local CELL_STYLES = {
    SUCCESS = { icon = READY_CHECK .. "Waiting", label = "Deciding..." },
    ACCEPTED = { icon = READY_CHECK .. "Ready", label = "Accepted" },
    DECLINED = { icon = READY_CHECK .. "NotReady", label = "Declined" },
    BUSY = { text = "busy", r = 1, g = 0.6, b = 0, label = "Busy" },
    HAS = { text = "has", r = 0.6, g = 0.6, b = 0.6, label = "Already on this quest" },
    ALREADY_DONE = { text = "done", r = 0.3, g = 1, b = 0.3, label = "Already completed this quest" },
    TIMEOUT = { text = "?", r = 1, g = 0.6, b = 0, label = "No answer (they may have already completed it)" },
    CANT = { text = "can't", r = 1, g = 0.3, b = 0.3, label = "Can't take this quest" },
}
CELL_STYLES.ONQUEST = CELL_STYLES.HAS
local ROW_HEIGHT, NAME_WIDTH, COL_WIDTH, PAD, MIN_WIDTH = 16, 200, 64, 12, 300

local shareRun, shareWindow
local FinishSharing, UpdateShareWindow

local function CellOnEnter(self)
    if not self.result then
        return
    end
    local style = CELL_STYLES[self.result.kind] or CELL_STYLES.CANT
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(shareRun and shareRun.fullNames[self.name] or self.name)
    GameTooltip:AddLine(self.result.msg or style.label, 1, 1, 1, true)
    GameTooltip:Show()
end

local function SaveWindowPosition(self)
    self:StopMovingOrSizing()
    local point, _, relativePoint, x, y = self:GetPoint()
    QuestTrackToggleDB.sharePos = { point, relativePoint, x, y }
end

local function CreateShareWindow()
    local f = CreateFrame("Frame", "QuestTrackToggleShareWindow", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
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
    f:SetScript("OnDragStop", SaveWindowPosition)
    local pos = QuestTrackToggleDB.sharePos
    if pos then
        f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else
        f:SetPoint("CENTER", 0, 120)
    end
    tinsert(UISpecialFrames, f:GetName())

    f.Title = f:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    f.Title:SetPoint("TOPLEFT", PAD, -PAD)
    f.Title:SetPoint("TOPRIGHT", -30, -PAD)
    f.Title:SetJustifyH("LEFT")
    f.Title:SetWordWrap(false)

    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", 0, 0)

    f.Cancel = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    f.Cancel:SetSize(80, 22)
    f.Cancel:SetPoint("BOTTOMRIGHT", -PAD + 4, PAD - 4)
    f.Cancel:SetText(CANCEL)
    f.Cancel:SetScript("OnClick", function()
        if sharing then
            FinishSharing("cancelled")
        end
    end)

    f.Status = f:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    f.Status:SetPoint("LEFT", f, "BOTTOMLEFT", PAD, PAD + 7)
    f.Status:SetJustifyH("LEFT")
    f.Status:SetWordWrap(false)

    f.columns, f.rows, f.elapsed = {}, {}, 0
    f:SetScript("OnUpdate", function(self, elapsed)
        self.elapsed = self.elapsed + elapsed
        if self.elapsed >= 0.5 then
            self.elapsed = 0
            if sharing and sharing.retryAt then
                UpdateShareWindow()
            end
        end
    end)
    return f
end

local function ColumnOnEnter(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText(shareRun and shareRun.fullNames[self.name] or self.name)
    GameTooltip:Show()
end

local function GetColumn(f, j)
    local column = f.columns[j]
    if not column then
        column = CreateFrame("Frame", nil, f)
        column:SetSize(COL_WIDTH, 14)
        column:EnableMouse(true)
        column.Text = column:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        column.Text:SetAllPoints()
        column.Text:SetWordWrap(false)
        column:SetScript("OnEnter", ColumnOnEnter)
        column:SetScript("OnLeave", GameTooltip_Hide)
        f.columns[j] = column
    end
    return column
end

local function GetRow(f, i)
    local row = f.rows[i]
    if not row then
        row = CreateFrame("Frame", nil, f)
        row:SetHeight(ROW_HEIGHT)
        row.Marker = row:CreateTexture(nil, "ARTWORK")
        row.Marker:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
        row.Marker:SetSize(12, 12)
        row.Marker:SetPoint("LEFT")
        row.Title = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        row.Title:SetPoint("LEFT", 14, 0)
        row.Title:SetWidth(NAME_WIDTH - 18)
        row.Title:SetJustifyH("LEFT")
        row.Title:SetWordWrap(false)
        row.Unsharable = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
        row.Unsharable:SetPoint("LEFT", NAME_WIDTH, 0)
        row.Unsharable:SetText("unsharable")
        row.cells = {}
        f.rows[i] = row
    end
    return row
end

local function GetCell(row, j)
    local cell = row.cells[j]
    if not cell then
        cell = CreateFrame("Frame", nil, row)
        cell:SetSize(COL_WIDTH, ROW_HEIGHT)
        cell:SetPoint("LEFT", NAME_WIDTH + (j - 1) * COL_WIDTH, 0)
        cell:EnableMouse(true)
        cell.Icon = cell:CreateTexture(nil, "ARTWORK")
        cell.Icon:SetSize(14, 14)
        cell.Icon:SetPoint("CENTER")
        cell.Text = cell:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        cell.Text:SetPoint("CENTER")
        cell:SetScript("OnEnter", CellOnEnter)
        cell:SetScript("OnLeave", GameTooltip_Hide)
        row.cells[j] = cell
    end
    return cell
end

local function SetCell(cell, name, result)
    cell.name, cell.result = name, result
    local style = result and (CELL_STYLES[result.kind] or CELL_STYLES.CANT)
    if style and style.icon then
        cell.Icon:SetTexture(style.icon)
        cell.Icon:Show()
        cell.Text:Hide()
        return
    end
    cell.Icon:Hide()
    if style then
        cell.Text:SetText(style.text)
        cell.Text:SetTextColor(style.r, style.g, style.b)
    else
        cell.Text:SetText("·")
        cell.Text:SetTextColor(0.5, 0.5, 0.5)
    end
    cell.Text:Show()
end

local function StatusText(s)
    if s.finished then
        return s.note or (s.stopReason and ("Stopped: " .. s.stopReason .. ".")) or "Finished."
    end
    if s.retryAt then
        return ("Retrying %s in %ds"):format(s.retryTitle, math.max(1, math.ceil(s.retryAt - GetTime())))
    end
    local waiting = {}
    for name in pairs(s.pending) do
        waiting[#waiting + 1] = name
    end
    if #waiting > 0 then
        table.sort(waiting)
        return "Waiting on " .. table.concat(waiting, ", ")
    end
    return "Sending..."
end

function UpdateShareWindow()
    local f, s = shareWindow, shareRun
    if not (f and s and f:IsShown()) then
        return
    end

    local width = math.max(MIN_WIDTH, PAD * 2 + NAME_WIDTH + #s.members * COL_WIDTH)
    f:SetWidth(width)
    f.Title:SetText(s.finished and s.summary or ("Sharing %s  %d/%d"):format(s.label, s.done, s.total))

    local top = -PAD - 22
    for j, name in ipairs(s.members) do
        local column = GetColumn(f, j)
        column:SetPoint("TOPLEFT", PAD + NAME_WIDTH + (j - 1) * COL_WIDTH, top)
        column.name = name
        column.Text:SetText(name)
        column:Show()
    end
    for j = #s.members + 1, #f.columns do
        f.columns[j]:Hide()
    end

    top = top - 16
    for i, entry in ipairs(s.entries) do
        local row = GetRow(f, i)
        row:SetPoint("TOPLEFT", PAD, top - (i - 1) * ROW_HEIGHT)
        row:SetWidth(width - PAD * 2)
        row.Marker:SetShown(s.current == entry)
        row.Title:SetText(entry.title)
        if s.current == entry then
            row.Title:SetTextColor(1, 1, 1)
        elseif entry.settled then
            row.Title:SetTextColor(1, 0.82, 0)
        else
            row.Title:SetTextColor(0.5, 0.5, 0.5)
        end
        row.Unsharable:SetWidth(#s.members * COL_WIDTH)
        row.Unsharable:SetShown(entry.unsharable == true)
        local cellCount = entry.unsharable and 0 or #s.members
        for j = 1, cellCount do
            local cell = GetCell(row, j)
            SetCell(cell, s.members[j], entry.results[s.members[j]])
            cell:Show()
        end
        for j = cellCount + 1, #row.cells do
            row.cells[j]:Hide()
        end
        row:Show()
    end
    for i = #s.entries + 1, #f.rows do
        f.rows[i]:Hide()
    end

    f:SetHeight(PAD * 2 + 22 + 16 + #s.entries * ROW_HEIGHT + 34)
    f.Status:SetWidth(width - PAD * 2 - 90)
    f.Status:SetText(StatusText(s))
    f.Cancel:SetShown(not s.finished)
end

local function ShowShareWindow()
    if not shareWindow then
        shareWindow = CreateShareWindow()
    end
    shareWindow:Show()
    UpdateShareWindow()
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
    UpdateShareWindow()
    if ns.OnShareChanged then
        ns.OnShareChanged()
    end
end

local function Record(entry, name, kind, msg)
    local old = entry.results[name]
    if old and (old.kind == "ACCEPTED" or old.kind == "ALREADY_DONE") then
        return
    end
    entry.results[name] = { kind = kind, msg = msg }
end

local function MarkHas(entry, units)
    for _, unit in ipairs(units) do
        if C_QuestLog.IsUnitOnQuest(unit, entry.id) then
            Record(entry, (UnitName(unit)), "HAS")
        end
    end
end

function FinishSharing(reason)
    local s = sharing
    sharing = nil
    s.finished, s.current, s.retryAt, s.stopReason = true, nil, nil, reason
    if reason then
        s.summary = ("%s: stopped, shared %d of %d"):format(s.label, s.shared, s.total)
    else
        local extras = {}
        if s.declined > 0 then
            extras[#extras + 1] = ("%d declined"):format(s.declined)
        end
        if s.completed > 0 then
            extras[#extras + 1] = ("%d already completed"):format(s.completed)
        end
        if s.skipped > 0 then
            extras[#extras + 1] = ("%d skipped"):format(s.skipped)
        end
        if s.alreadyHad > 0 then
            extras[#extras + 1] = ("%d already had"):format(s.alreadyHad)
        end
        local suffix = #extras > 0 and (" (" .. table.concat(extras, ", ") .. ")") or ""
        s.summary = ("%s: shared %d of %d%s"):format(s.label, s.shared, s.total, suffix)
    end
    if not s.quiet then
        Print(s.summary .. (reason and (" (" .. reason .. ").") or "."))
    end
    ShareChanged()
    if ns.OnSharingFinished then
        ns.OnSharingFinished(s)
    end
end

local function SettleCurrent(s)
    local entry = s.current
    s.current = nil
    if not entry then
        return
    end
    for name in pairs(s.pending) do
        Record(entry, name, "TIMEOUT")
    end
    for _, name in ipairs(s.expected) do
        if not s.answered[name] then
            Record(entry, name, "TIMEOUT")
        end
    end
    if entry.busy and entry.tries < MAX_TRIES then
        entry.retryAt = GetTime() + RETRY_WAIT
        s.queue[#s.queue + 1] = entry
        return
    end
    entry.settled = true
    s.done = s.done + 1
    if entry.accepted then
        s.shared = s.shared + 1
    elseif entry.declined then
        s.declined = s.declined + 1
    elseif entry.completed then
        s.completed = s.completed + 1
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
    s.retryAt = nil

    local units = PartyUnits()
    local entry, missing
    while #s.queue > 0 do
        entry = table.remove(s.queue, 1)
        missing = IsInLog(entry.id) and MissingNames(entry.id, units) or {}
        if #missing > 0 then
            break
        end
        MarkHas(entry, units)
        entry.settled = true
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
        s.retryAt, s.retryTitle = entry.retryAt, entry.title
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

local function NameKey(name)
    return (strlower(name):gsub("%s", ""))
end

local function ResolveName(s, raw)
    local name = raw:gsub("|H.-|h(.-)|h", "%1"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    name = name:gsub("^%[(.*)%]$", "%1")
    return s.lookup[NameKey(name)]
        or s.lookup[NameKey(name:match("^[^-]+") or name)]
        or s.lookup[NameKey(name:match("^%S+") or name)]
        or name
end

local function StartSharing(quests, label, opts)
    opts = opts or {}
    local units = PartyUnits()
    local members, fullNames, lookup = {}, {}, {}
    for i, unit in ipairs(units) do
        local short = UnitName(unit)
        local full = GetUnitName(unit, true) or short
        members[i], fullNames[short] = short, full
        lookup[NameKey(full)] = short
        lookup[NameKey(short)] = short
    end
    local entries, queue = {}, {}
    for i, info in ipairs(quests) do
        local entry = { id = info.questID, title = info.title or ("Quest " .. info.questID), tries = 0, results = {} }
        entries[i] = entry
        if not C_QuestLog.IsPushableQuest(entry.id) then
            entry.unsharable = true
        else
            MarkHas(entry, units)
            if #MissingNames(entry.id, units) > 0 then
                queue[#queue + 1] = entry
            else
                entry.settled = true
            end
        end
    end
    if #queue == 0 then
        local run = {
            zone = opts.zone, label = label, quiet = opts.quiet, request = opts.request,
            members = members, fullNames = fullNames, entries = entries, finished = true,
            summary = label .. ": nothing to share", note = "Your party has every shareable quest.",
        }
        if not opts.quiet then
            shareRun = run
            ShowShareWindow()
        end
        if ns.OnSharingFinished then
            ns.OnSharingFinished(run)
        end
        return
    end
    sharing = {
        zone = opts.zone, label = label, quiet = opts.quiet, request = opts.request,
        members = members, fullNames = fullNames, lookup = lookup, entries = entries, queue = queue,
        total = #queue, step = 0, pending = {}, expected = {}, answered = {},
        done = 0, shared = 0, declined = 0, completed = 0, skipped = 0, alreadyHad = 0,
    }
    if not opts.quiet then
        shareRun = sharing
        ShowShareWindow()
    end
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

local function OnPushReply(kind, name, msg)
    local s, entry = sharing, sharing.current
    s.answered[name] = true
    Record(entry, name, kind, not CELL_STYLES[kind] and msg or nil)
    if kind == "SUCCESS" then
        s.pending[name] = true
    else
        s.pending[name] = nil
        if kind == "ACCEPTED" then
            entry.accepted = true
        elseif kind == "DECLINED" then
            entry.declined = true
        elseif kind == "ALREADY_DONE" then
            entry.completed = true
        elseif kind == "BUSY" then
            entry.busy = true
        end
    end

    if not next(s.pending) and AllAnswered(s) then
        AdvanceSharing()
    else
        ShareChanged()
    end
end

local function OnSystemMessage(msg)
    if not (sharing and sharing.current and type(msg) == "string") then
        return
    end
    if not pushPatterns then
        BuildPushPatterns()
    end
    for _, p in ipairs(pushPatterns) do
        local name = msg:match(p.pattern)
        if name then
            OnPushReply(p.kind, ResolveName(sharing, name), msg)
            return
        end
    end
end

local function ShareOnClick(self)
    local header = self:GetParent()
    local zone = header.ButtonText:GetText() or "this zone"
    if sharing then
        if sharing.zone == zone then
            ShowShareWindow()
        end
        return
    end
    StartSharing(ZoneQuests(header.questLogIndex), zone .. " quests", { zone = zone })
end

local function ShareOnEnter(self)
    local zone = self:GetParent().ButtonText:GetText() or "this zone"
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if sharing and sharing.zone == zone then
        GameTooltip:SetText(("Sharing %s quests (%d/%d)"):format(zone, sharing.done, sharing.total))
        GameTooltip:AddLine(StatusText(sharing), 1, 1, 1)
        GameTooltip:AddLine("Click to show the status window.", 0.6, 0.6, 0.6)
    elseif sharing then
        GameTooltip:SetText(("Already sharing %s."):format(sharing.label), 0.6, 0.6, 0.6)
    elseif self.count > 0 then
        GameTooltip:SetText(("Share %d quest%s in %s your party is missing"):format(self.count, self.count == 1 and "" or "s", zone))
        GameTooltip:AddLine("Sends one at a time, waiting for everyone to answer.", 1, 1, 1)
    elseif #PartyUnits() == 0 then
        GameTooltip:SetText("Nobody else in your party is online.")
    elseif #PartyUnits() < GetNumSubgroupMembers() then
        GameTooltip:SetText(("Everyone online has every shareable quest in %s."):format(zone))
    else
        GameTooltip:SetText(("Your party has every shareable quest in %s."):format(zone))
        GameTooltip:AddLine("Click to see who has what.", 1, 1, 1)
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
    button:SetShown(GetNumSubgroupMembers() > 0 and #ZoneQuests(header.questLogIndex) > 0)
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

ns.Print = Print
ns.NumLogEntries = NumLogEntries
ns.IsQuestEntry = IsQuestEntry
ns.IsInLog = IsInLog
ns.IsComplete = IsComplete
ns.CanAbandon = CanAbandon
ns.ConfirmAbandon = ConfirmAbandon
ns.AbandonQuests = AbandonQuests
ns.DescribeQuests = DescribeQuests
ns.ListQuests = ListQuests
ns.PartyUnits = PartyUnits
ns.StartSharing = StartSharing
ns.ShowShareWindow = ShowShareWindow
ns.CELL_STYLES = CELL_STYLES
ns.GetSharing = function()
    return sharing
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("QUEST_WATCH_LIST_CHANGED")
events:RegisterEvent("QUEST_LOG_UPDATE")
events:RegisterEvent("PLAYER_LEVEL_UP")
events:RegisterEvent("CHAT_MSG_SYSTEM")
events:RegisterEvent("UI_ERROR_MESSAGE")
events:RegisterEvent("UI_INFO_MESSAGE")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
events:RegisterEvent("UNIT_QUEST_LOG_CHANGED")
events:SetScript("OnEvent", function(_, event, arg1, arg2)
    if event == "ADDON_LOADED" then
        if arg1 == ADDON_NAME then
            QuestTrackToggleDB = QuestTrackToggleDB or {}
        end
        Setup()
    elseif event == "PLAYER_LOGIN" then
        Setup()
    elseif event == "CHAT_MSG_SYSTEM" then
        OnSystemMessage(arg1)
    elseif event == "UI_ERROR_MESSAGE" or event == "UI_INFO_MESSAGE" then
        OnSystemMessage(type(arg2) == "string" and arg2 or arg1)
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
    elseif msg == "party" then
        ns.TogglePartyWindow()
    else
        Toggle()
    end
end
