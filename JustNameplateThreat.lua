-- Shows the player's threat next to each enemy nameplate. The value is computed
-- like Blizzard's UnitFrame_UpdateThreatIndicator does for the Target Frame:
-- percentage of the lead over the second in threat while tanking, raw
-- percentage otherwise, hidden when there is none.

local ADDON_NAME = ...

local UPDATE_INTERVAL = 0.5 -- same as TargetFrameMixin:OnUpdate
local THREAT_STATE_ORANGE = 2

local MIN_TEXT_SIZE, MAX_TEXT_SIZE, DEFAULT_TEXT_SIZE = 8, 32, 12

local issecret = issecretvalue or function() return false end

local displays = {} -- by nameplate frame (the game recycles them)
local active = {}   -- by unit token

-- Shared by every label, so resizing it resizes them all.
local threatFont = CreateFont("JustNameplateThreatFont")
threatFont:CopyFontObject(GameFontHighlightOutline)

local function ApplyTextSize()
    local file, _, flags = threatFont:GetFont()
    threatFont:SetFont(file, JustNameplateThreatDB.textSize, flags)
end

local function CreateDisplay(plate)
    local display = CreateFrame("Frame", nil, plate)
    display:SetSize(1, 1)
    display:Hide()

    local function CreateLabel()
        local label = display:CreateFontString(nil, "OVERLAY", "JustNameplateThreatFont")
        label:SetPoint("RIGHT")
        return label
    end
    display.text = CreateLabel()
    -- Only used when the game hides from addons whether the player is tanking.
    display.leadText = CreateLabel()

    return display
end

local function IsShown(frame)
    if not frame then
        return false
    end
    local shown = frame:IsShown()
    return not issecret(shown) and shown
end

local function UpdateAnchor(display, plate)
    local unitFrame = plate.UnitFrame
    local anchor = unitFrame and unitFrame.HealthBarsContainer or plate
    -- The raid marker and the elite/rare icon sit on the left, never together.
    if unitFrame and IsShown(unitFrame.RaidTargetFrame) then
        anchor = unitFrame.RaidTargetFrame
    elseif unitFrame and IsShown(unitFrame.ClassificationFrame) then
        anchor = unitFrame.ClassificationFrame
    end

    if display.anchor ~= anchor then
        display.anchor = anchor
        display:ClearAllPoints()
        display:SetPoint("RIGHT", anchor, "LEFT", -4, 0)
    end
end

local function SetValue(label, value)
    if issecret(value) or (value and value ~= 0) then
        label:SetFormattedText("%1.0f%%", value)
        return true
    end
    label:SetText("")
    return false
end

-- Same colors as the number on the Target Frame: the game's color for the
-- threat state, orange when a tank does not have aggro.
local function SetColor(label, hasAggro, state)
    if not hasAggro and PlayerUtil.IsPlayerEffectivelyTank() then
        state = THREAT_STATE_ORANGE
    end
    if state and not issecret(state) then
        label:SetTextColor(GetThreatStatusColor(state))
    else
        label:SetTextColor(1, 1, 1)
    end
end

local function Update(unit)
    local plate = active[unit]
    local display = displays[plate]

    local canAttack, isDead = UnitCanAttack("player", unit), UnitIsDead(unit)
    if (not issecret(canAttack) and not canAttack) or (not issecret(isDead) and isDead) then
        display:Hide()
        return
    end

    local isTanking, detailedState, _, rawPercentage = UnitDetailedThreatSituation("player", unit)
    local state = UnitThreatSituation("player", unit)
    if detailedState and not issecret(detailedState) then
        state = detailedState
    end
    if issecret(isTanking) and not issecret(state) then
        isTanking = state ~= nil and state >= 2
    end
    local shown
    if issecret(isTanking) then
        -- Can't branch on it: fill both values and let the game pick the visible one.
        local hasRaw = SetValue(display.text, rawPercentage)
        local lead = UnitThreatPercentageOfLead("player", unit)
        local hasLead = SetValue(display.leadText, lead)
        SetColor(display.text, false, state)
        SetColor(display.leadText, true, state)
        display.text:SetAlphaFromBoolean(isTanking, 0, 1)
        display.leadText:SetAlphaFromBoolean(isTanking, 1, 0)
        shown = hasRaw or hasLead
    else
        local value = rawPercentage
        if isTanking then
            value = UnitThreatPercentageOfLead("player", unit)
        end
        shown = SetValue(display.text, value)
        SetColor(display.text, isTanking, state)
        display.text:SetAlpha(1)
        display.leadText:SetText("")
    end

    if shown then
        UpdateAnchor(display, plate)
    end
    display:SetShown(shown)
end

local function UpdateAll()
    for unit in pairs(active) do
        Update(unit)
    end
end

local function CreateOptions()
    local panel = CreateFrame("Frame")

    local function AddText(text, font, anchor, x, y)
        local label = panel:CreateFontString(nil, "ARTWORK", font)
        label:SetPoint("TOPLEFT", anchor, anchor == panel and "TOPLEFT" or "BOTTOMLEFT", x, y)
        label:SetWidth(560)
        label:SetJustifyH("LEFT")
        label:SetText(text)
        return label
    end

    local title = AddText("JustNameplateThreat", "GameFontNormalLarge", panel, 16, -16)
    local sizeHeading = AddText("Text size", "GameFontNormal", title, 0, -20)
    local slider = CreateFrame("Slider", nil, panel, "BackdropTemplate")
    slider:SetOrientation("HORIZONTAL")
    slider:SetSize(220, 17)
    slider:SetPoint("TOPLEFT", sizeHeading, "BOTTOMLEFT", 0, -10)
    slider:SetBackdrop({
        bgFile = "Interface\\Buttons\\UI-SliderBar-Background",
        edgeFile = "Interface\\Buttons\\UI-SliderBar-Border",
        tile = true, tileSize = 8, edgeSize = 8,
        insets = { left = 3, right = 3, top = 6, bottom = 6 },
    })
    slider:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
    slider:SetMinMaxValues(MIN_TEXT_SIZE, MAX_TEXT_SIZE)
    slider:SetValueStep(1)
    slider:SetObeyStepOnDrag(true)
    local sizeValue = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    sizeValue:SetPoint("LEFT", slider, "RIGHT", 12, 0)
    sizeValue:SetText(JustNameplateThreatDB.textSize)
    local preview = panel:CreateFontString(nil, "ARTWORK", "JustNameplateThreatFont")
    preview:SetPoint("LEFT", slider, "RIGHT", 44, 0)
    preview:SetText("100%")
    slider:SetScript("OnValueChanged", function(_, value)
        JustNameplateThreatDB.textSize = math.floor(value + 0.5)
        sizeValue:SetText(JustNameplateThreatDB.textSize)
        ApplyTextSize()
        UpdateAll()
    end)

    slider:SetValue(JustNameplateThreatDB.textSize)

    Settings.RegisterAddOnCategory(Settings.RegisterCanvasLayoutCategory(panel, "JustNameplateThreat"))
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("NAME_PLATE_UNIT_ADDED")
frame:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
frame:RegisterEvent("UNIT_THREAT_LIST_UPDATE")

frame:SetScript("OnEvent", function(_, event, unit)
    if issecret(unit) then
        return
    end
    if event == "ADDON_LOADED" then
        if unit == ADDON_NAME then
            frame:UnregisterEvent("ADDON_LOADED")
            JustNameplateThreatDB = JustNameplateThreatDB or {}
            JustNameplateThreatDB.textSize = JustNameplateThreatDB.textSize or DEFAULT_TEXT_SIZE
            -- Settings of older versions.
            JustNameplateThreatDB.defaultMode = nil
            JustNameplateThreatDB.targetFrameColors = nil
            ApplyTextSize()
            CreateOptions()
        end
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        local plate = C_NamePlate.GetNamePlateForUnit(unit)
        if plate then
            displays[plate] = displays[plate] or CreateDisplay(plate)
            active[unit] = plate
            Update(unit)
        end
    elseif event == "NAME_PLATE_UNIT_REMOVED" then
        local plate = active[unit]
        if plate then
            displays[plate]:Hide()
            active[unit] = nil
        end
    elseif active[unit] then
        Update(unit)
    end
end)

C_Timer.NewTicker(UPDATE_INTERVAL, UpdateAll)
