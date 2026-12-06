local ADDON_NAME = ...

local MAX_WATCHES = (Constants and Constants.QuestWatchConsts and Constants.QuestWatchConsts.MAX_QUEST_WATCHES) or 25
local MANUAL_WATCH = Enum and Enum.QuestWatchType and Enum.QuestWatchType.Manual
local BUTTON_WIDTH, BUTTON_HEIGHT, STRIP_HEIGHT = 90, 22, 37

local button

local function Print(msg)
    print("|cff33ff99QuestTrackToggle|r: " .. msg)
end

local function NumLogEntries()
    if C_QuestLog.GetNumQuestLogEntries then
        return (C_QuestLog.GetNumQuestLogEntries())
    end
    return (GetNumQuestLogEntries())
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
        if info and not info.isHeader and not info.isHidden and info.questID and info.questID ~= 0 then
            ids[#ids + 1] = info.questID
            inLog[info.questID] = true
        end
    end
    return ids, inLog
end

local function IsTracked(id)
    return C_QuestLog.GetQuestWatchType(id) ~= nil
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
    local count = C_QuestLog.GetNumQuestWatches()

    local function Track(id)
        if count >= MAX_WATCHES or IsTracked(id) then
            return
        end
        C_QuestLog.AddQuestWatch(id, MANUAL_WATCH)
        if IsTracked(id) then
            count = count + 1
        end
    end

    for _, id in ipairs(QuestTrackToggleDB.saved or {}) do
        if inLog[id] then
            Track(id)
        end
    end
    for _, id in ipairs(logIDs) do
        Track(id)
    end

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

local function UpdateButton()
    if button then
        button:SetText(C_QuestLog.GetNumQuestWatches() > 0 and "Untrack All" or "Track All")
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

local function CreateButton()
    if button or not (QuestMapFrame and QuestMapFrame.QuestsFrame and QuestScrollFrame) then
        return
    end

    button = CreateFrame("Button", "QuestTrackToggleButton", QuestMapFrame.QuestsFrame, "UIPanelButtonTemplate")
    button:SetSize(BUTTON_WIDTH, BUTTON_HEIGHT)

    ShiftList()
    -- Blizzard re-anchors the list on layout changes; only a fresh TOPLEFT needs shifting again.
    hooksecurefunc(QuestScrollFrame, "SetPoint", function(_, point)
        if point == "TOPLEFT" then
            ShiftList()
        end
    end)

    button:SetPoint("TOPRIGHT", QuestMapFrame.QuestsFrame, "TOPRIGHT", 0, -(STRIP_HEIGHT - BUTTON_HEIGHT) / 2)
    button:SetFrameLevel(QuestScrollFrame:GetFrameLevel() + 10)

    button:SetScript("OnClick", Toggle)
    button:SetScript("OnShow", UpdateButton)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if C_QuestLog.GetNumQuestWatches() > 0 then
            GameTooltip:SetText("Untrack all quests")
            GameTooltip:AddLine("Remembers what you had tracked.", 1, 1, 1)
        else
            GameTooltip:SetText("Track all quests")
            GameTooltip:AddLine("Restores your saved picks first, then fills in the rest.", 1, 1, 1)
        end
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", GameTooltip_Hide)

    UpdateButton()
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("QUEST_WATCH_LIST_CHANGED")
events:RegisterEvent("QUEST_LOG_UPDATE")
events:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 == ADDON_NAME then
            QuestTrackToggleDB = QuestTrackToggleDB or {}
        end
        CreateButton()
    elseif event == "PLAYER_LOGIN" then
        CreateButton()
    else
        UpdateButton()
    end
end)

SLASH_QUESTTRACKTOGGLE1 = "/qtt"
SlashCmdList.QUESTTRACKTOGGLE = Toggle
