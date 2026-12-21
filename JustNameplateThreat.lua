-- Shows the player's threat next to each enemy nameplate. The value is computed
-- like Blizzard's UnitFrame_UpdateThreatIndicator does for the Target Frame:
-- percentage of the lead over the second in threat while tanking, raw
-- percentage otherwise, hidden when there is none.

local ADDON_NAME = ...

local UPDATE_INTERVAL = 0.5 -- same as TargetFrameMixin:OnUpdate
local THREAT_STATE_ORANGE = 2

local MODE_DPS, MODE_TANK = "DPS", "TANK"

-- Threat percentages of the color gradient: green, then a solid yellow band,
-- then red. For Dps/Healer, red and the end of the yellow band are relative to
-- the percentage that pulls aggro: 110% in melee range, 130% at range.
local DPS_GREEN_AT, DPS_YELLOW_AT = 60, 75
local DPS_YELLOW_MARGIN, DPS_RED_MARGIN = 20, 5
local DEFAULT_PULL_AT = 110
local TANK_GREEN_AT, TANK_YELLOW_AT, TANK_YELLOW_END, TANK_RED_AT = 100, 90, 75, 50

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

-- The role assigned inside an instance wins over the default mode.
local function IsTankMode()
    if IsInInstance() then
        local role = UnitGroupRolesAssigned("player")
        if not issecret(role) and role and role ~= "NONE" then
            return role == "TANK"
        end
    end
    return JustNameplateThreatDB.defaultMode == MODE_TANK
end

-- 0 = green, 0.5 = yellow, 1 = red
local function SetDangerColor(label, danger)
    label:SetTextColor(math.min(danger * 2, 1), math.min((1 - danger) * 2, 1), 0)
end

-- How far value is from one threshold to the other (0-1), in either direction.
local function GetProgress(value, from, to)
    return math.min(math.max((value - from) / (to - from), 0), 1)
end

local function GetDanger(value, greenAt, yellowAt, yellowEnd, redAt)
    return (GetProgress(value, greenAt, yellowAt) + GetProgress(value, yellowEnd, redAt)) / 2
end

-- The scaled percentage is 100 when aggro is pulled, so its ratio with the raw
-- one tells which threshold applies at the current distance.
local function GetPullPercentage(raw, scaled)
    if raw and scaled and not issecret(raw) and not issecret(scaled) and raw > 0 and scaled > 0 then
        return math.min(math.max(raw / scaled * 100, 110), 130)
    end
    return DEFAULT_PULL_AT
end

-- Same colors as the number on the Target Frame: the game's color for the
-- threat state, orange when a tank does not have aggro.
local function SetTargetFrameColor(label, hasAggro, state)
    if not hasAggro and PlayerUtil.IsPlayerEffectivelyTank() then
        state = THREAT_STATE_ORANGE
    end
    if state and not issecret(state) then
        label:SetTextColor(GetThreatStatusColor(state))
    else
        label:SetTextColor(1, 1, 1)
    end
end

-- Having aggro is always red for Dps/Healer, not having it always is for Tank.
-- "state" is the game's 0-3 threat state: it stays readable on enemies (bosses)
-- whose exact percentage is hidden from addons.
local function SetColor(label, value, hasAggro, tankMode, state, pullAt)
    if JustNameplateThreatDB.targetFrameColors then
        SetTargetFrameColor(label, hasAggro, state)
    elseif not tankMode and value and not issecret(value) and value < 0.5 then
        SetDangerColor(label, 0) -- shown as 0%: no threat to worry about, even with aggro
    elseif (hasAggro or false) ~= tankMode then
        SetDangerColor(label, 1)
    elseif value and not issecret(value) then
        if tankMode then
            SetDangerColor(label, GetDanger(value, TANK_GREEN_AT, TANK_YELLOW_AT, TANK_YELLOW_END, TANK_RED_AT))
        else
            SetDangerColor(label, GetDanger(value, DPS_GREEN_AT, DPS_YELLOW_AT,
                pullAt - DPS_YELLOW_MARGIN, pullAt - DPS_RED_MARGIN))
        end
    elseif state and not issecret(state) then
        if tankMode then
            SetDangerColor(label, state == 3 and 0 or 0.5) -- 2: someone is above you
        else
            SetDangerColor(label, state == 0 and 0 or 1) -- 1: you are above the tank
        end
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

    local isTanking, detailedState, scaledPercentage, rawPercentage = UnitDetailedThreatSituation("player", unit)
    local state = UnitThreatSituation("player", unit)
    if detailedState and not issecret(detailedState) then
        state = detailedState
    end
    if issecret(isTanking) and not issecret(state) then
        isTanking = state ~= nil and state >= 2
    end
    local tankMode = IsTankMode()
    local pullAt = GetPullPercentage(rawPercentage, scaledPercentage)
    local shown
    if issecret(isTanking) then
        -- Can't branch on it: fill both values and let the game pick the visible one.
        local hasRaw = SetValue(display.text, rawPercentage)
        local lead = UnitThreatPercentageOfLead("player", unit)
        local hasLead = SetValue(display.leadText, lead)
        SetColor(display.text, rawPercentage, false, tankMode, state, pullAt)
        SetColor(display.leadText, lead, true, tankMode, state, pullAt)
        display.text:SetAlphaFromBoolean(isTanking, 0, 1)
        display.leadText:SetAlphaFromBoolean(isTanking, 1, 0)
        shown = hasRaw or hasLead
    else
        local value = rawPercentage
        if isTanking then
            value = UnitThreatPercentageOfLead("player", unit)
        end
        shown = SetValue(display.text, value)
        SetColor(display.text, value, isTanking, tankMode, state, pullAt)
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

    local radios = {}
    local checkbox, slider
    local function Refresh()
        local targetFrameColors = JustNameplateThreatDB.targetFrameColors
        checkbox:SetChecked(targetFrameColors)
        for mode, radio in pairs(radios) do
            radio:SetChecked(JustNameplateThreatDB.defaultMode == mode)
            radio:SetEnabled(not targetFrameColors)
            radio:SetAlpha(targetFrameColors and 0.5 or 1)
        end
        slider:SetValue(JustNameplateThreatDB.textSize)
    end

    local function AddRadio(mode, text, description, anchor, x)
        local radio = CreateFrame("CheckButton", nil, panel, "UIRadioButtonTemplate")
        radio:SetSize(16, 16)
        radio:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", x, -14)
        local label = radio:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        label:SetPoint("LEFT", radio, "RIGHT", 6, 0)
        label:SetText(text)
        radio:SetHitRectInsets(0, -(label:GetStringWidth() + 8), 0, 0)
        radio:SetScript("OnClick", function()
            JustNameplateThreatDB.defaultMode = mode
            Refresh()
            UpdateAll()
        end)
        radios[mode] = radio
        return AddText(description, "GameFontHighlightSmall", radio, 22, -4)
    end

    local title = AddText("JustNameplateThreat", "GameFontNormalLarge", panel, 16, -16)
    local colorHeading = AddText("Colors", "GameFontNormal", title, 0, -20)
    checkbox = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    checkbox:SetSize(26, 26)
    checkbox:SetPoint("TOPLEFT", colorHeading, "BOTTOMLEFT", -4, -6)
    local checkboxLabel = checkbox:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    checkboxLabel:SetPoint("LEFT", checkbox, "RIGHT", 4, 1)
    checkboxLabel:SetText("Use the Target Frame colors")
    checkbox:SetHitRectInsets(0, -(checkboxLabel:GetStringWidth() + 8), 0, 0)
    checkbox:SetScript("OnClick", function(self)
        JustNameplateThreatDB.targetFrameColors = self:GetChecked() and true or false
        Refresh()
        UpdateAll()
    end)
    local colorText = AddText("The text has the color the game gives to the number on the Target Frame: gray for low threat,"
        .. " yellow when you are above the current target, orange when you are losing aggro, red when you have it."
        .. " If you are a tank, it is orange while you do not have aggro. Turn it off to use the modes below.",
        "GameFontHighlightSmall", checkbox, 30, -2)
    local heading = AddText("Default mode", "GameFontNormal", colorText, -26, -20)
    local dpsText = AddRadio(MODE_DPS, "Dps/Healer",
        "Low threat is good: the text is green, turns yellow from 75% and red just before you pull aggro: from 105% in"
        .. " melee range (you pull at 110%), from 125% at range (you pull at 130%). It is always red while you have aggro, except at 0%.", heading, 0)
    local tankText = AddRadio(MODE_TANK, "Tank",
        "The opposite, high threat is good: while you have aggro the text is green from 100% up, and below 100% it fades"
        .. " to yellow (90%-75%) and then red. It is always red while you do not have aggro.", dpsText, -22)
    local roleText = AddText("If you have a role assigned inside an instance, that role is used instead of the default mode.",
        "GameFontHighlightSmall", tankText, -22, -18)

    local sizeHeading = AddText("Text size", "GameFontNormal", roleText, 0, -20)
    slider = CreateFrame("Slider", nil, panel, "BackdropTemplate")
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

    panel:SetScript("OnShow", Refresh)
    Refresh()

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
            JustNameplateThreatDB.defaultMode = JustNameplateThreatDB.defaultMode or MODE_DPS
            if JustNameplateThreatDB.targetFrameColors == nil then
                JustNameplateThreatDB.targetFrameColors = true
            end
            JustNameplateThreatDB.textSize = JustNameplateThreatDB.textSize or DEFAULT_TEXT_SIZE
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
