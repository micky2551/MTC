-- Luau, Roblox client, place 120925904082047 v44, Roblox PHRST runtime.
if not game:IsLoaded() then game.Loaded:Wait() end
if game.PlaceId ~= 120925904082047 then
    warn("Goirola: This script supports place 120925904082047 only.")
    return
end
if type(isfile) ~= "function" or type(readfile) ~= "function"
    or type(writefile) ~= "function" then
    warn("Goirola: This executor needs isfile, readfile, and writefile for saved presets.")
    return
end
local preflight_rs = game:GetService("ReplicatedStorage")
local required_paths = {
    {preflight_rs, {"PHRST", "ShellModules"}, true},
    {preflight_rs, {"PHRST", "Shells", "GlobalConstants"}, true},
    {preflight_rs, {"PHRST", "Shells", "FiringTable"}, true},
    {preflight_rs, {"Interface", "Gunner", "Ammo"}, true},
    {preflight_rs, {"Vehicles", "Ammo", "AmmoState"}, true},
    {preflight_rs, {"Events", "PlacementEvent"}},
    {preflight_rs, {"Events", "DestroyPlacementEvent"}},
    {workspace, {"PlacedBuildings"}},
}
local missing_path
local preflight_deadline = os.clock() + 15
repeat
    missing_path = nil
    for _, required in ipairs(required_paths) do
        local node = required[1]
        for _, name in ipairs(required[2]) do
            node = node and node:FindFirstChild(name)
        end
        if not node or (required[3] and not node:IsA("ModuleScript")) then
            missing_path = table.concat(required[2], ".")
            break
        end
        required[4] = node
    end
    if missing_path then task.wait(0.2) end
until not missing_path or os.clock() >= preflight_deadline
if missing_path then
    warn("Goirola: Required game component is unavailable: " .. missing_path)
    return
end
for _, required in ipairs(required_paths) do
    if required[3] then
        local ok, err = pcall(require, required[4])
        if not ok then
            warn("Goirola: Could not load " .. table.concat(required[2], ".") .. ": " .. tostring(err))
            return
        end
    end
end
if getgenv and getgenv()._EnemyMinimapCleanup then
    pcall(getgenv()._EnemyMinimapCleanup)
end

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local LocalPlayer = Players.LocalPlayer

local COLOR_ENEMY_PLAYER = Color3.fromRGB(255, 45, 45)
local COLOR_ENEMY_VEHICLE = Color3.fromRGB(45, 140, 255)
local COLOR_ENEMY_HELI = Color3.fromRGB(45, 225, 95)
local NEUTRAL_COLOR_STR = tostring(BrickColor.new("Medium stone grey"))

local cachedMinimapRef, cachedTopLeft, cachedBottomRight, cachedSpawnedVehicles

local function getMapBounds()
    if not cachedMinimapRef or not cachedMinimapRef.Parent then
        cachedMinimapRef = ReplicatedStorage:FindFirstChild("MinimapRef")
        cachedTopLeft = nil
        cachedBottomRight = nil
    end
    if cachedMinimapRef then
        if not cachedTopLeft or cachedTopLeft.Parent ~= cachedMinimapRef then
            cachedTopLeft = cachedMinimapRef:FindFirstChild("TopLeft")
        end
        if not cachedBottomRight or cachedBottomRight.Parent ~= cachedMinimapRef then
            cachedBottomRight = cachedMinimapRef:FindFirstChild("BottomRight")
        end
    end
    return cachedTopLeft, cachedBottomRight
end

local function getSpawnedVehicles()
    if not cachedSpawnedVehicles or not cachedSpawnedVehicles.Parent then
        cachedSpawnedVehicles = workspace:FindFirstChild("SpawnedVehicles")
    end
    return cachedSpawnedVehicles
end

local function isCombatTeam(team)
    return team ~= nil and team.Name ~= "Neutral" and team.Name ~= "Spectator"
end

local function isHeliModel(model)
    for _, attr in {"MinimapIcon", "MinimapIconName", "VehicleGeneralClass", "Type"} do
        local val = model:GetAttribute(attr)
        if type(val) == "string" and string.find(string.lower(val), "heli", 1, true) then
            return true
        end
    end
    return false
end

local function findVehicleModel(seatPart, svFolder)
    if not seatPart or not svFolder then return nil end
    local cur = seatPart.Parent
    while cur and cur ~= workspace do
        if cur:IsA("Model") and cur.Parent == svFolder then
            return cur
        end
        cur = cur.Parent
    end
    return nil
end

local function getModelPosition(model)
    local ok, pivot = pcall(model.GetPivot, model)
    if ok and pivot then
        return pivot.Position
    end
    local pp = model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart")
    return pp and pp.Position or nil
end

local function worldToMapUDim2(worldPos, topLeft, bottomRight)
    local p1 = topLeft.Position
    local p2 = bottomRight.Position
    local dx = p2.X - p1.X
    local dz = p2.Z - p1.Z
    local sx = if math.abs(dx) > 0.001 then math.clamp((worldPos.X - p1.X) / dx, 0, 1) else 0.5
    local sz = if math.abs(dz) > 0.001 then math.clamp((worldPos.Z - p1.Z) / dz, 0, 1) else 0.5
    return UDim2.fromScale(sx, sz)
end

local function makeDot(color, sizePx, zIndex)
    local dot = Instance.new("TextButton")
    dot.Text = ""
    dot.AutoButtonColor = false
    dot.Size = UDim2.fromOffset(sizePx, sizePx)
    dot.AnchorPoint = Vector2.new(0.5, 0.5)
    dot.BackgroundColor3 = color
    dot.BorderSizePixel = 0
    dot.ZIndex = zIndex
    dot.Visible = false

    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(1, 0)
    corner.Parent = dot

    local stroke = Instance.new("UIStroke")
    stroke.Color = Color3.new(0, 0, 0)
    stroke.Thickness = 1
    stroke.Transparency = 0.25
    stroke.Parent = dot

    return dot
end

local uiRoot = LocalPlayer:WaitForChild("PlayerGui")

local oldHost = uiRoot:FindFirstChild("MinimapOverlayHost")
if oldHost then oldHost:Destroy() end

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "MinimapOverlayHost"
screenGui.DisplayOrder = 105
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = true
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.Parent = uiRoot

local clipFrame = Instance.new("Frame")
clipFrame.Name = "Clip"
clipFrame.BackgroundTransparency = 1
clipFrame.BorderSizePixel = 0
clipFrame.ClipsDescendants = true
clipFrame.Visible = false
clipFrame.Parent = screenGui

local overlayFrame = Instance.new("Frame")
overlayFrame.Name = "Overlay"
overlayFrame.BackgroundTransparency = 1
overlayFrame.BorderSizePixel = 0
overlayFrame.Parent = clipFrame

-- Luau, Roblox client, place 120925904082047 version 44, Roblox engine version queried at runtime.
local selected_target = nil
local projectile_camera_active = false
local stop_extras = function() end
local missile_mode = {enabled = false}
local tank_auto = {enabled = false}
local arc_high = true
local preview_index = 1
local last_update = 0
local ballistic_alive = true
local ballistic_connections = {}
local shell_modules, global_constants
local module_error
do
    local ok, err = pcall(function()
        local phrst = ReplicatedStorage:FindFirstChild("PHRST")
        assert(phrst and phrst:FindFirstChild("Shells"), "PHRST unavailable")
        shell_modules = require(phrst.ShellModules)
        global_constants = require(phrst.Shells.GlobalConstants)
    end)
    if not ok then module_error = tostring(err) end
end

local panel = Instance.new("Frame")
panel.Name = "BallisticsPanel"
panel.Size = UDim2.fromOffset(380, 548)
panel.Position = UDim2.new(1, -392, 0, 86)
panel.BackgroundColor3 = Color3.fromRGB(18, 26, 35)
panel.BorderSizePixel = 0
panel.Parent = screenGui
local panel_corner = Instance.new("UICorner")
panel_corner.CornerRadius = UDim.new(0, 12)
panel_corner.Parent = panel
local panel_stroke = Instance.new("UIStroke")
panel_stroke.Color = Color3.fromRGB(70, 99, 120)
panel_stroke.Transparency = 0.35
panel_stroke.Parent = panel
local ui_scale = Instance.new("UIScale")
ui_scale.Parent = panel

local header = Instance.new("Frame")
header.Name = "DragHeader"
header.Size = UDim2.new(1, 0, 0, 46)
header.BackgroundColor3 = Color3.fromRGB(31, 48, 63)
header.BorderSizePixel = 0
header.Active = true
header.Parent = panel
local header_corner = Instance.new("UICorner")
header_corner.CornerRadius = UDim.new(0, 12)
header_corner.Parent = header
local title = Instance.new("TextLabel")
title.Name = "Title"
title.Position = UDim2.fromOffset(14, 7)
title.Size = UDim2.fromOffset(42, 32)
title.BackgroundTransparency = 1
title.Text = "GOI"
title.TextColor3 = Color3.fromRGB(232, 244, 250)
title.Font = Enum.Font.GothamBold
title.TextSize = 16
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = header
local collapse_button = Instance.new("TextButton")
collapse_button.Name = "Collapse"
collapse_button.Size = UDim2.fromOffset(34, 30)
collapse_button.Position = UDim2.new(1, -41, 0, 8)
collapse_button.BackgroundColor3 = Color3.fromRGB(55, 76, 94)
collapse_button.TextColor3 = Color3.new(1, 1, 1)
collapse_button.TextSize = 19
collapse_button.Text = "−"
collapse_button.Parent = header
local collapse_corner = Instance.new("UICorner")
collapse_corner.CornerRadius = UDim.new(0, 7)
collapse_corner.Parent = collapse_button

local hint = Instance.new("TextLabel")
hint.Name = "Hint"
hint.Position = UDim2.fromOffset(12, 53)
hint.Size = UDim2.new(1, -24, 0, 32)
hint.BackgroundTransparency = 1
hint.Text = "Select a colored dot on the map • Red, Player, Blue, Ship, Green, Helicopter." 
hint.TextColor3 = Color3.fromRGB(162, 191, 211)
hint.TextSize = 13
hint.TextXAlignment = Enum.TextXAlignment.Left
hint.TextWrapped = true
hint.Parent = panel

local collapsed = false
local active_page = "main"
local armor_page
local settings_page
local collapsible = {hint}
local function refresh_scale()
    local camera = workspace.CurrentCamera
    if not camera then return end
    local viewport = camera.ViewportSize
    ui_scale.Scale = math.min(1, math.max(0.55, (viewport.X - 24) / 380),
        math.max(0.55, (viewport.Y - 24) / 482))
end
refresh_scale()
local gui_input = game:GetService("UserInputService")
local dragging, drag_start, panel_start
local function clamp_panel(x, y)
    local viewport = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1920, 1080)
    local origin = screenGui.AbsolutePosition
    return math.clamp(x + origin.X, 8, math.max(8, viewport.X - panel.AbsoluteSize.X - 8)) - origin.X,
        math.clamp(y + origin.Y, 8, math.max(8, viewport.Y - panel.AbsoluteSize.Y - 8)) - origin.Y
end
table.insert(ballistic_connections, header.InputBegan:Connect(function(input)
    if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then return end
    dragging = input
    drag_start = input.Position
    panel_start = panel.AbsolutePosition - screenGui.AbsolutePosition
end))
table.insert(ballistic_connections, gui_input.InputChanged:Connect(function(input)
    if not dragging then return end
    if input.UserInputType ~= Enum.UserInputType.MouseMovement and input.UserInputType ~= Enum.UserInputType.Touch then return end
    local delta = input.Position - drag_start
    local x, y = clamp_panel(panel_start.X + delta.X, panel_start.Y + delta.Y)
    panel.Position = UDim2.fromOffset(x, y)
end))
table.insert(ballistic_connections, gui_input.InputEnded:Connect(function(input)
    if input == dragging or (dragging and input.UserInputType == Enum.UserInputType.MouseButton1) then dragging = nil end
end))
table.insert(ballistic_connections, RunService.Heartbeat:Connect(function()
    local old = ui_scale.Scale
    refresh_scale()
    if old ~= ui_scale.Scale and panel.Position.X.Scale == 0 then
        local x, y = clamp_panel(panel.Position.X.Offset, panel.Position.Y.Offset)
        panel.Position = UDim2.fromOffset(x, y)
    end
end))
table.insert(ballistic_connections, collapse_button.Activated:Connect(function()
    collapsed = not collapsed
    panel.Size = UDim2.fromOffset(380, collapsed and 46 or 548)
    collapse_button.Text = collapsed and "+" or "−"
    for _, item in collapsible do item.Visible = not collapsed and active_page == "main" end
    if armor_page then armor_page.Visible = not collapsed and active_page == "armor" end
    if settings_page then settings_page.Visible = not collapsed and active_page == "settings" end
end))

local result_label = Instance.new("TextLabel")
result_label.Name = "Result"
result_label.Position = UDim2.fromOffset(14, 91)
result_label.Size = UDim2.new(1, -28, 0, 178)
result_label.BackgroundTransparency = 1
result_label.TextColor3 = Color3.fromRGB(235, 240, 250)
result_label.Font = Enum.Font.Code
result_label.TextSize = 13
result_label.TextXAlignment = Enum.TextXAlignment.Left
result_label.TextYAlignment = Enum.TextYAlignment.Top
result_label.TextWrapped = true
result_label.Text = "Projectile trajectory\nPress the colored dots on the minimap to auto aim\nUse the gun controlled by the PHRST system."
result_label.Parent = panel
table.insert(collapsible, result_label)

local function make_control(text, x, width, callback)
    local button = Instance.new("TextButton")
    button.Size = UDim2.fromOffset(width, 30)
    button.Position = UDim2.fromOffset(x, 307)
    button.BackgroundColor3 = Color3.fromRGB(43, 72, 91)
    button.TextColor3 = Color3.new(1, 1, 1)
    button.TextSize = 14
    button.Text = text
    button.Parent = panel
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 7)
    corner.Parent = button
    table.insert(collapsible, button)
    table.insert(ballistic_connections, button.Activated:Connect(callback))
    return button
end

local path_dots = {}
for i = 1, 42 do
    local dot = Instance.new("Frame")
    dot.Name = "Trajectory_" .. i
    dot.Size = UDim2.fromOffset(i == 42 and 10 or 3, i == 42 and 10 or 3)
    dot.AnchorPoint = Vector2.new(0.5, 0.5)
    dot.BackgroundColor3 = Color3.fromRGB(255, 210, 75)
    dot.BorderSizePixel = 0
    dot.ZIndex = 4
    dot.Visible = false
    dot.Parent = overlayFrame
    path_dots[i] = dot
end

local function hide_path()
    for _, dot in path_dots do dot.Visible = false end
end

-- Native CmdAngle accepts relative yaw and negative elevation in radians.
local aim_solution = nil
local aim_session = nil
local aim_active = false
local last_aim_tick = 0
local aim_status = Instance.new("TextLabel")
aim_status.Name = "AutoAimStatus"
aim_status.Position = UDim2.fromOffset(12, 275)
aim_status.Size = UDim2.new(1, -24, 0, 28)
aim_status.BackgroundTransparency = 1
aim_status.TextColor3 = Color3.fromRGB(115, 215, 255)
aim_status.TextSize = 14
aim_status.Text = "Press the colored dot to start auto aiming • + Stop"
aim_status.Parent = panel
table.insert(collapsible, aim_status)

local function stop_auto_aim(message)
    aim_active = false
    aim_solution = nil
    local session = aim_session
    aim_session = nil
    if session then
        pcall(function()
            session.command:SetAttribute("type", "none")
            session.command.Value = Vector3.new(0, 0, os.clock())
            session.command:SetAttribute("type", session.old_type)
            local character = LocalPlayer.Character
            local humanoid = character and character:FindFirstChildOfClass("Humanoid")
            if session.opened_scope and humanoid and humanoid.SeatPart == session.seat
                and session.scope.Parent and session.scope.Visible then
                session.toggle:Fire()
            end
        end)
    end
    aim_status.Text = message or "Auto-aim has stopped • Press the colored dot to start."
end

local function request_auto_aim(settings, solution)
    if projectile_camera_active then return end
    if not aim_active then return end
    if aim_session and aim_session.seat ~= settings.seat then
        stop_auto_aim("Seat changed • Press the colored dot to start over.")
        return
    end
    if not aim_session then
        local data = game:GetService("ReplicatedFirst"):FindFirstChild("NewGuiData")
        local gunner = data and data:FindFirstChild("Gunner")
        local gui = LocalPlayer.PlayerGui:FindFirstChild("GunAim")
        local scope = gui and gui:FindFirstChild("Aim")
        local operating = gunner and gunner.Data:FindFirstChild("OperatingTurret")
        if not (scope and operating and operating.Value == settings.weapon.Parent.Parent) then
            stop_auto_aim("The turret control system is not ready yet. • Press the colored dot again.")
            return
        end
        local command = gunner.Data.CmdAngle
        aim_session = {seat = settings.seat, command = command, old_type = command:GetAttribute("type"),
            scope = scope, toggle = gunner.Mobile.Aim, opened_scope = not scope.Visible,
            last_direction = -settings.muzzle.CFrame.LookVector, last_motion = os.clock()}
        if not scope.Visible then gunner.Mobile.Aim:Fire() end
    end
    aim_solution = {settings = settings, direction = solution.direction * math.cos(solution.angle)
        + Vector3.yAxis * math.sin(solution.angle), updated = os.clock()}
end

local function drive_auto_aim()
    if projectile_camera_active then return end
    if not aim_active or not aim_session or not aim_solution then return end
    local session = aim_session
    local settings = aim_solution.settings
    local character = LocalPlayer.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    if not humanoid or humanoid.Health <= 0 or humanoid.SeatPart ~= session.seat then
        stop_auto_aim("Leave your seat • Auto-aim stops.")
        return
    end
    if not selected_target or not selected_target.Parent or not settings.muzzle.Parent
        or not settings.weapon.Parent or os.clock() - aim_solution.updated > 2.5 then
        stop_auto_aim("Target or weapon data has expired • Stop aiming.")
        return
    end
    if not session.scope.Visible then
        stop_auto_aim("Aim mode turned off • Auto aim stops.")
        return
    end
    local current = -settings.muzzle.CFrame.LookVector
    local desired = aim_solution.direction
    local yaw = math.atan2(desired.X, -desired.Z) - math.atan2(current.X, -current.Z)
    yaw = math.atan2(math.sin(yaw), math.cos(yaw))
    local elevation = math.asin(math.clamp(desired.Y, -1, 1)) - math.asin(math.clamp(current.Y, -1, 1))
    -- acos(dot) loses precision close to zero degrees, which matters at long range.
    local error_angle = math.deg(math.atan2(current:Cross(desired).Magnitude,
        math.clamp(current:Dot(desired), -1, 1)))
    local settle_angle = tank_auto.enabled and 0.02 or 0.2
    if (current - session.last_direction).Magnitude > 0.001 then
        session.last_motion = os.clock()
        session.last_direction = current
    end
    if error_angle > settle_angle and os.clock() - session.last_motion > 4 then
        stop_auto_aim("The barrel does not reach this angle. • Check turret limits or change trajectory.")
        return
    end
    if error_angle <= settle_angle then
        session.last_motion = os.clock()
        yaw, elevation = 0, 0
        aim_status.Text = "Aligned • Error " .. string.format("%.2f°", error_angle) .. " • + Stop"
    else
        aim_status.Text = "Adjusting traverse/elevation • Error " .. string.format("%.2f°", error_angle) .. " • + Stop"
    end
    session.command:SetAttribute("type", "none")
    session.command.Value = Vector3.new(math.clamp(yaw, -0.04, 0.04), -math.clamp(elevation, -0.04, 0.04), os.clock())
end

table.insert(ballistic_connections, RunService.Heartbeat:Connect(function()
    if os.clock() - last_aim_tick < 0.1 then return end
    last_aim_tick = os.clock()
    local ok, err = pcall(drive_auto_aim)
    if not ok then stop_auto_aim("Stopped due to error •" .. tostring(err)) end
end))
local input_service = game:GetService("UserInputService")
local settings_file = "Goirola_UI_Settings_" .. LocalPlayer.Name .. "_"
    .. tostring(LocalPlayer.UserId) .. ".json"
local settings_json = game:GetService("HttpService")
local default_keybinds = {
    toggleUI = "F4",
    cancel = "Plus",
    reload = "None",
    camera = "None",
    missile = "None",
    tank = "None",
    armorInstall = "None",
}
local keybinds = table.clone(default_keybinds)
local function valid_key_name(name)
    if name == "None" or name == "Plus" then return true end
    if type(name) ~= "string" then return false end
    local ok, item = pcall(function() return Enum.KeyCode[name] end)
    return ok and item ~= nil and name ~= "Unknown"
end
pcall(function()
    if isfile(settings_file) then
        local payload = settings_json:JSONDecode(readfile(settings_file))
        local saved = type(payload) == "table" and payload.keybinds
        if type(payload) == "table" and payload.ownerName == LocalPlayer.Name
            and payload.ownerUserId == LocalPlayer.UserId and type(saved) == "table" then
            for action in pairs(default_keybinds) do
                if valid_key_name(saved[action]) then keybinds[action] = saved[action] end
            end
        end
    end
end)
if keybinds.toggleUI == "None" then keybinds.toggleUI = "F4" end
local capture_action = nil
local capture_handler = nil
local shortcut_actions = {
    cancel = function()
        stop_extras()
        stop_auto_aim()
        if getgenv and getgenv()._GoirolaArmorPresets
            and getgenv()._GoirolaArmorPresets.status().busy then
            getgenv()._GoirolaArmorPresets.stop()
        end
    end,
}
local function matches_key(input, name)
    if not name or name == "None" then return false end
    if name == "Plus" then
        return input.KeyCode == Enum.KeyCode.Plus
            or input.KeyCode == Enum.KeyCode.KeypadPlus
            or (input.KeyCode == Enum.KeyCode.Equals
                and (input_service:IsKeyDown(Enum.KeyCode.LeftShift)
                    or input_service:IsKeyDown(Enum.KeyCode.RightShift)))
    end
    return input.KeyCode.Name == name
end

table.insert(ballistic_connections, input_service.WindowFocusReleased:Connect(function()
    stop_auto_aim("Switched out of the game • Press the colored dot to restart.")
end))
table.insert(ballistic_connections, input_service.InputBegan:Connect(function(input, game_processed)
    if capture_action then
        if capture_handler then capture_handler(input) end
        return
    end
    if input_service:GetFocusedTextBox() then return end
    if matches_key(input, keybinds.toggleUI) then
        panel.Visible = not panel.Visible
        return
    end
    if game_processed then return end
    for action, callback in pairs(shortcut_actions) do
        if matches_key(input, keybinds[action]) then
            callback()
            return
        end
    end
end))


local function select_target(target)
    stop_auto_aim()
    aim_active = target ~= nil and not missile_mode.enabled
    selected_target = target
    last_update = 0
    hide_path()
end

local function bind_target(dot, target)
    dot.Activated:Connect(function() select_target(target) end)
end

local arc_button
arc_button = make_control("high way", 12, 99, function()
    arc_high = not arc_high
    arc_button.Text = arc_high and "High arc" or "Low arc"
    last_update = 0
end)
make_control("Bullet type", 119, 132, function()
    preview_index += 1
    last_update = 0
end)
make_control("cancel", 260, 108, function()
    stop_extras()
    select_target(nil)
    result_label.Text = "Canceled\n Press the colored dot to recalculate."
end)

local function unwrap_muzzle(value)
    for _ = 1, 4 do
        if value and value:IsA("ObjectValue") then value = value.Value else break end
    end
    if value and value:IsA("BasePart") then return value.Position, value end
    if value and value:IsA("Attachment") then return value.WorldPosition, value.Parent end
    return nil
end

local function get_weapon(seat_override)
    local character = LocalPlayer.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    local seat = seat_override or (humanoid and humanoid.SeatPart)
    if not seat then return nil, "Please sit at the PHRST weapon control." end
    local model = seat.Parent
    while model and model ~= workspace and not model:FindFirstChild("Turrets") do model = model.Parent end
    if not model or model == workspace then return nil, "No Turrets found for this weapon." end
    local candidates = {}
    local selected_value = game:GetService("ReplicatedFirst"):FindFirstChild("NewGuiData")
    local selected_weapon = selected_value and selected_value.Gunner.Weapons.Data.CurrentlySelected.Value
    for _, turret in model.Turrets:GetChildren() do
        local control = turret:FindFirstChild("Control")
        local weapons = turret:FindFirstChild("Weapons")
        if control and control:IsA("ObjectValue") and control.Value == seat and weapons then
            for _, weapon in weapons:GetChildren() do
                local muzzle_ref = weapon:FindFirstChild("CurrentMuzzle") or weapon:FindFirstChild("Muzzle")
                if muzzle_ref then
                    local prefix = weapon.Name .. ":"
                    for key, shell_data in pairs(shell_modules) do
                        if type(key) == "string" and key:sub(1, #prefix) == prefix
                            and type(shell_data) == "table" and shell_data.Classification == "Mortar" then
                            table.insert(candidates, weapon)
                            break
                        end
                    end
                end
            end
        end
    end
    if #candidates == 0 then return nil, "No PHRST mortars were found in this seat." end
    local weapon = candidates[1]
    for _, candidate in candidates do
        if candidate == selected_weapon then weapon = candidate break end
    end
    local origin, muzzle = unwrap_muzzle(weapon:FindFirstChild("CurrentMuzzle") or weapon:FindFirstChild("Muzzle"))
    if not origin then return nil, "The barrel position was not found." end
    local loaded = weapon:FindFirstChild("CurrentlyLoaded")
    local ammo_name = loaded and loaded.Value
    local shell = ammo_name and shell_modules[weapon.Name .. ":" .. ammo_name]
    local preview = false
    if not shell then
        local keys = {}
        local prefix = weapon.Name .. ":"
        for key, value in pairs(shell_modules) do
            if type(key) == "string" and key:sub(1, #prefix) == prefix
                and type(value) == "table" and value.Classification == "Mortar" then
                table.insert(keys, key)
            end
        end
        table.sort(keys)
        if #keys == 0 then return nil, "Ammunition value not found." .. weapon.Name end
        local key = keys[(preview_index - 1) % #keys + 1]
        shell = shell_modules[key]
        ammo_name = key:sub(#prefix + 1)
        preview = true
    end
    if shell.Behavior ~= "Default" or shell.KSTAM or shell.BoostTime then
        return nil, "This type of projectile propulsion is not supported yet."
    end
    local speed = shell.MuzzleSpeed
    local gravity = shell.Gravity or -global_constants.mtostud(global_constants.ProjectileGravity)
    if type(speed) ~= "number" or speed <= 0 or type(gravity) ~= "number" or gravity >= 0 then
        return nil, "Velocity or gravity values ​​are not supported."
    end
    if muzzle:IsA("BasePart") and muzzle.AssemblyLinearVelocity.Magnitude > 1 then
        return nil, "Stop the launch pad before calculating the trajectory."
    end
    return {origin = origin, model = model, weapon = weapon, shell = shell, seat = seat, muzzle = muzzle,
        speed = speed, gravity = gravity, ammo_name = ammo_name, preview = preview}
end

-- Match the game's FiringTable integration, including quadratic drag.
local function trace_angle(settings, angle, distance, collect)
    local vx = math.cos(angle) * settings.speed
    local vy = math.sin(angle) * settings.speed
    local x, y, elapsed = 0, 0, 0
    local points = collect and {{x = 0, y = 0}} or nil
    local lifetime = math.min(settings.shell.Lifetime or 30, 200)
    local drag = settings.shell.Drag or 0
    local drag_k = settings.shell.DragK or 0
    for frame = 1, math.ceil(lifetime * 60) do
        local steps = math.max(1, math.round(math.sqrt(vx * vx + vy * vy) / 1200))
        local dt = 1 / (60 * steps)
        for _ = 1, steps do
            local old_x, old_y, old_time = x, y, elapsed
            vy += settings.gravity * dt
            vx -= vx * drag * dt
            local decay = math.exp(-drag_k * math.sqrt(vx * vx + vy * vy) * dt)
            vx *= decay
            vy *= decay
            x += vx * dt
            y += vy * dt
            elapsed += dt
            if x >= distance then
                local fraction = (distance - old_x) / (x - old_x)
                local end_y = old_y + (y - old_y) * fraction
                if points then table.insert(points, {x = distance, y = end_y}) end
                return end_y, old_time + dt * fraction, points
            end
            if vx <= 0.001 or elapsed >= lifetime then return nil end
        end
        if points and frame % 6 == 0 then table.insert(points, {x = x, y = y}) end
    end
    return nil
end

local function solve_arc(settings, target, high)
    local delta = target - settings.origin
    local horizontal = Vector3.new(delta.X, 0, delta.Z)
    local distance = horizontal.Magnitude
    if distance < 1 then return nil end
    local roots = {}
    local previous_angle, previous_error
    for degrees = -85, 89, 2 do
        local angle = math.rad(degrees)
        local height = trace_angle(settings, angle, distance, false)
        local boundary = height == nil
        if boundary and previous_angle then
            local valid_angle, invalid_angle = previous_angle, angle
            for _ = 1, 18 do
                local middle = (valid_angle + invalid_angle) / 2
                if trace_angle(settings, middle, distance, false) then
                    valid_angle = middle
                else
                    invalid_angle = middle
                end
            end
            angle = valid_angle
            height = trace_angle(settings, angle, distance, false)
        end
        if height then
            local error_y = height - delta.Y
            if previous_error and previous_error * error_y <= 0 then
                local left, right, left_error = previous_angle, angle, previous_error
                for _ = 1, 20 do
                    local middle = (left + right) / 2
                    local middle_y = trace_angle(settings, middle, distance, false)
                    if not middle_y then break end
                    local middle_error = middle_y - delta.Y
                    if left_error * middle_error <= 0 then right = middle else left, left_error = middle, middle_error end
                end
                table.insert(roots, (left + right) / 2)
            end
            previous_angle, previous_error = angle, error_y
            if boundary then previous_angle, previous_error = nil, nil end
        else
            previous_angle, previous_error = nil, nil
        end
    end
    if #roots == 0 then return nil end
    local angle = high and roots[#roots] or roots[1]
    local height, flight_time, points = trace_angle(settings, angle, distance, true)
    if not height or math.abs(height - delta.Y) > 0.5 then return nil end
    return {angle = angle, time = flight_time, points = points, direction = horizontal.Unit,
        distance = distance, residual = math.abs(height - delta.Y), branches = #roots}
end

local function target_position()
    if not selected_target or not selected_target.Parent then return nil end
    if selected_target:IsA("Player") then
        if not isCombatTeam(selected_target.Team) or selected_target.TeamColor == LocalPlayer.TeamColor then return nil end
        local char = selected_target.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        local root = char and char:FindFirstChild("HumanoidRootPart")
        if root and hum and hum.Health > 0 then return root.Position, char end
        return nil
    end
    if selected_target:GetAttribute("Exploded") then return nil end
    local team = selected_target:GetAttribute("Team")
    if team and tostring(team) == tostring(LocalPlayer.TeamColor) then return nil end
    return getModelPosition(selected_target), selected_target
end

local function update_ballistics()
    hide_path()
    if not selected_target then return end
    if module_error then stop_auto_aim() result_label.Text = "Can't load ammo value\n" .. module_error return end
    if not isCombatTeam(LocalPlayer.Team) then stop_auto_aim() result_label.Text = "Waiting to join the battle team" return end
    local target, target_model = target_position()
    if not target then select_target(nil) result_label.Text = "The target disappears or becomes incapacitated." return end
    local settings, reason = get_weapon()
    if not settings then stop_auto_aim(reason) result_label.Text = reason return end
    local solution = solve_arc(settings, target, arc_high)
    if not solution then
        stop_auto_aim("There is no calculated trajectory • Stop aiming.")
        result_label.Text = settings.ammo_name .. "\n No target trajectory found within the bullet's lifetime. \n Try another type of bullet when it is not loaded."
        return
    end
    request_auto_aim(settings, solution)
    local azimuth = (math.deg(math.atan2(solution.direction.X, -solution.direction.Z)) + 360) % 360
    local origin = settings.origin
    local points = solution.points
    local ray_params = RaycastParams.new()
    ray_params.FilterType = Enum.RaycastFilterType.Exclude
    ray_params.FilterDescendantsInstances = {settings.model, LocalPlayer.Character}
    ray_params.RespectCanCollide = true
    local impact = target
    local obstruction = false
    local previous = origin
    local visible_points = {origin}
    for _, point in points do
        local position = origin + solution.direction * point.x + Vector3.new(0, point.y, 0)
        local segment = position - previous
        if segment.Magnitude > 0.001 then
            local hit = workspace:Raycast(previous, segment, ray_params)
            if hit then
                impact = hit.Position
                table.insert(visible_points, impact)
                obstruction = not hit.Instance:IsDescendantOf(target_model) and (impact - target).Magnitude > 5
                break
            end
        end
        previous = position
        table.insert(visible_points, position)
    end
    local top_left, bottom_right = getMapBounds()
    if top_left and bottom_right then
        for i = 1, 41 do
            local position = visible_points[math.clamp(math.round((i - 1) / 40 * (#visible_points - 1)) + 1, 1, #visible_points)]
            local dot = path_dots[i]
            dot.Position = worldToMapUDim2(position, top_left, bottom_right)
            dot.Visible = true
        end
        path_dots[42].Position = worldToMapUDim2(impact, top_left, bottom_right)
        path_dots[42].BackgroundColor3 = obstruction and Color3.fromRGB(255, 100, 50) or Color3.fromRGB(255, 210, 75)
        path_dots[42].Visible = true
    end
    local meters = global_constants.studtom
    result_label.Text = string.format(
        "%s\n%s%s\nElevation %.2f° | Azimuth %.2f° (-Z=0°)\nRange %.1f m | Flight time %.2f s\nSpeed %.1f m/s | g %.2f m/s²\nImpact XYZ %.1f, %.1f, %.1f studs\n%s\nCurrent target position • In-game drag",
        selected_target.Name, settings.preview and "Preview •" or "Already packed •", settings.ammo_name,
        math.deg(solution.angle), azimuth, meters(solution.distance), solution.time,
        meters(settings.speed), meters(-settings.gravity), impact.X, impact.Y, impact.Z,
        obstruction and "Encountered an obstacle before reaching the goal" or (solution.branches == 1 and "Found 1 calculated trajectory." or (arc_high and "high way" or "low way")))
end

local heartbeat = RunService.Heartbeat:Connect(function()
    if not ballistic_alive or missile_mode.enabled or tank_auto.enabled or not selected_target or os.clock() - last_update < 1 then return end
    last_update = os.clock()
    local ok, err = pcall(update_ballistics)
    if not ok then stop_auto_aim() hide_path() result_label.Text = "Unsuccessful calculation\n" .. tostring(err) end
end)
table.insert(ballistic_connections, heartbeat)

-- Luau, Roblox client, PHRST ammo and projectile observers, verified place v44.
local ammo_ui = require(ReplicatedStorage.Interface.Gunner.Ammo)
local ammo_state = require(ReplicatedStorage.Vehicles.Ammo.AmmoState)
local reload_enabled = false
local follow_enabled = false
local reload_weapon, reload_seat
local preferred_shells = setmetatable({}, {__mode = "k"})
tank_auto.tank_target = nil
tank_auto.tank_missile_active = false
tank_auto.tank_ammo_choice = nil
tank_auto.isAirProximity = function(shell)
    if not shell or shell.Behavior ~= "Default" or shell.KSTAM
        or shell.BoostTime or type(shell.MuzzleSpeed) ~= "number" then return false end
    local display = tostring(shell.DisplayType or ""):upper()
    local shell_type = tostring(shell.ShellType or ""):upper()
    return display:find("PROX", 1, true) ~= nil
        or display:find("AIRBURST", 1, true) ~= nil
        or display:find("VT FUZE", 1, true) ~= nil
        or shell_type:find("PROX", 1, true) ~= nil
end
local smoke_vehicle, smoke_last_damage = nil, nil
local smoke_last_deploy = -math.huge
local smoke_cooldown = 10
table.insert(ballistic_connections, RunService.Heartbeat:Connect(function()
    if not ballistic_alive then return end
    local character = LocalPlayer.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    local seat = humanoid and humanoid.SeatPart
    local vehicle = seat
    while vehicle and vehicle ~= workspace and not vehicle:FindFirstChild("Turrets") do
        vehicle = vehicle.Parent
    end
    if not vehicle or vehicle == workspace then
        smoke_vehicle, smoke_last_damage = nil, nil
        return
    end
    if vehicle ~= smoke_vehicle then
        smoke_vehicle = vehicle
        smoke_last_damage = vehicle:GetAttribute("LastDamaged")
        return
    end
    local damaged = vehicle:GetAttribute("LastDamaged")
    if type(damaged) ~= "number" or damaged == smoke_last_damage then return end
    smoke_last_damage = damaged
    local now = os.clock()
    if now - smoke_last_deploy < smoke_cooldown then return end
    local gunner = game:GetService("ReplicatedFirst"):FindFirstChild("NewGuiData")
    gunner = gunner and gunner:FindFirstChild("Gunner")
    local switches = gunner and gunner:FindFirstChild("Switches")
    local smoke = switches and switches:FindFirstChild("Smoke")
    local signal = smoke and smoke:FindFirstChild("Signal")
    local enabled = smoke and smoke:FindFirstChild("Enabled")
    if signal and signal:IsA("BindableEvent") and enabled and enabled.Value then
        smoke_last_deploy = now
        signal:Fire()
    end
end))
local shell_snapshots = setmetatable({}, {__mode = "k"})
local last_load_request = 0
local last_feed_request = 0
local missing_weapon_since = nil
local pending_shot, camera_session
local recent_parts = {}
local seen_shots = {}
local shot_count, followed_count = 0, 0
local last_extras_tick = 0
local camera_binding = "EnemyMinimapProjectileCamera"
local extras_panel = Instance.new("Frame")
extras_panel.Name = "ReloadCameraPanel"
extras_panel.Size = UDim2.new(1, -24, 0, 88)
extras_panel.Position = UDim2.fromOffset(12, 345)
extras_panel.BackgroundColor3 = Color3.fromRGB(18, 26, 35)
extras_panel.BorderSizePixel = 0
extras_panel.Parent = panel
table.insert(collapsible, extras_panel)
local extras_corner = Instance.new("UICorner")
extras_corner.CornerRadius = UDim.new(0, 8)
extras_corner.Parent = extras_panel
local extras_status = Instance.new("TextLabel")
extras_status.Name = "Status"
extras_status.Position = UDim2.fromOffset(9, 40)
extras_status.Size = UDim2.new(1, -18, 0, 43)
extras_status.BackgroundTransparency = 1
extras_status.TextColor3 = Color3.new(1, 1, 1)
extras_status.TextSize = 12
extras_status.TextWrapped = true
extras_status.Text = "Turn on autoload to reload • Turn on the camera to follow after shooting \n+ Stop all systems."
extras_status.Parent = extras_panel

local function extras_button(x, text)
    local button = Instance.new("TextButton")
    button.Size = UDim2.fromOffset(164, 29)
    button.Position = UDim2.fromOffset(x, 7)
    button.BackgroundColor3 = Color3.fromRGB(45, 60, 78)
    button.TextColor3 = Color3.new(1, 1, 1)
    button.TextSize = 14
    button.Text = text
    button.Parent = extras_panel
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 6)
    corner.Parent = button
    return button
end
local reload_button = extras_button(10, "Autoload • Off")
local follow_button = extras_button(184, "Bullet Camera • Closed")

local function local_weapon()
    local character = LocalPlayer.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    local seat = humanoid and humanoid.Health > 0 and humanoid.SeatPart
    local data = game:GetService("ReplicatedFirst"):FindFirstChild("NewGuiData")
    local gunner = data and data:FindFirstChild("Gunner")
    local weapon = gunner and gunner.Weapons.Data.CurrentlySelected.Value
    local turret = weapon and weapon.Parent and weapon.Parent.Parent
    local control = turret and turret:FindFirstChild("Control")
    if seat and control and control.Value == seat then return weapon, seat, gunner end
    return nil
end

local function restore_camera(message)
    pending_shot = nil
    local session = camera_session
    camera_session = nil
    projectile_camera_active = false
    RunService:UnbindFromRenderStep(camera_binding)
    if session then
        pcall(function()
            if workspace.CurrentCamera == session.camera then
                session.camera.CameraType = session.camera_type
                local character = LocalPlayer.Character
                local humanoid = character and character:FindFirstChildOfClass("Humanoid")
                session.camera.CameraSubject = (session.subject and session.subject.Parent and session.subject) or humanoid
                session.camera.CFrame = session.cframe
                session.camera.Focus = session.focus
                session.camera.FieldOfView = session.fov
            end
            local _, seat, gunner = local_weapon()
            local gui = LocalPlayer.PlayerGui:FindFirstChild("GunAim")
            if session.was_scoped and seat == session.seat and gunner and gui and not gui.Aim.Visible then
                gunner.Mobile.Aim:Fire()
            end
        end)
        last_update = 0
    end
    if message then extras_status.Text = message end
end

local function begin_camera(part, shot)
    restore_camera()
    local camera = workspace.CurrentCamera
    local weapon, seat, gunner = local_weapon()
    if not camera or weapon ~= shot.weapon or seat ~= shot.seat then return end
    projectile_camera_active = true
    local scope = LocalPlayer.PlayerGui:FindFirstChild("GunAim")
    local was_scoped = scope and scope.Aim.Visible
    local saved = {camera = camera, camera_type = camera.CameraType, subject = camera.CameraSubject,
        cframe = camera.CFrame, focus = camera.Focus, fov = camera.FieldOfView,
        was_scoped = was_scoped, seat = seat, part = part, started = os.clock(),
        previous = part.Position, direction = shot.direction, lifetime = shot.lifetime,
        speed = shot.speed, last_motion = os.clock()}
    camera_session = saved
    -- Pause native scope input while the camera is following the shell.
    gunner.Data.CmdAngle:SetAttribute("type", "none")
    gunner.Data.CmdAngle.Value = Vector3.new(0, 0, os.clock())
    if was_scoped then gunner.Mobile.Aim:Fire() end
    followed_count += 1
    extras_status.Text = "Following real bullets • + Return to original view."
    RunService:BindToRenderStep(camera_binding, Enum.RenderPriority.Last.Value + 1, function(dt)
        local ok, err = pcall(function()
            if camera_session ~= saved then return end
            local _, current_seat = local_weapon()
            if not follow_enabled or current_seat ~= saved.seat or workspace.CurrentCamera ~= saved.camera
                or not part:IsDescendantOf(workspace) or os.clock() - saved.started > saved.lifetime + 2 then
                restore_camera("End of tracking • View restored.")
                return
            end
            local position = part.Position
            local delta = position - saved.previous
            if delta.Magnitude > math.max(120, saved.speed * math.max(dt, 1 / 60) * 4) then
                restore_camera("The bullet has ended. • View has been restored.")
                return
            end
            if delta.Magnitude > 0.001 then
                saved.direction = delta.Unit
                saved.last_motion = os.clock()
            elseif os.clock() - saved.last_motion > 0.75 then
                restore_camera("The bullet has stopped moving. • View has been restored.")
                return
            end
            saved.previous = position
            local direction = saved.direction
            local up = math.abs(direction:Dot(Vector3.yAxis)) > 0.98 and Vector3.zAxis or Vector3.yAxis
            local camera_position = position - direction * 7 + up * 1.5
            saved.camera.CameraType = Enum.CameraType.Scriptable
            saved.camera.CFrame = CFrame.lookAt(camera_position, position + direction * 30, up)
            saved.camera.Focus = CFrame.new(position)
            saved.camera.FieldOfView = 75
        end)
        if not ok then restore_camera("Stop the camera •" .. tostring(err)) end
    end)
end

local function set_reload_enabled(enabled)
    reload_enabled = enabled == true
    reload_button.Text = reload_enabled and "Auto Load • Open" or "Autoload • Off"
    reload_weapon, reload_seat = nil, nil
    last_load_request = 0
    missing_weapon_since = nil
    extras_status.Text = reload_enabled and "Wait to load the latest type. • Use spare ammunition as usual." or "The automatic loading command has been stopped."
end

local function set_follow_enabled(enabled)
    follow_enabled = enabled == true
    follow_button.Text = follow_enabled and "Bullet Camera • Open" or "Bullet Camera • Closed"
    if not follow_enabled then restore_camera("The tracking camera has been turned off.") end
end

stop_extras = function()
    if tank_auto.stop and tank_auto.enabled then tank_auto.stop() end
    if missile_mode.stop then missile_mode.stop() end
    set_reload_enabled(false)
    set_follow_enabled(false)
end
table.insert(ballistic_connections, reload_button.Activated:Connect(function() set_reload_enabled(not reload_enabled) end))
table.insert(ballistic_connections, follow_button.Activated:Connect(function() set_follow_enabled(not follow_enabled) end))

local function observe_ammo()
    local weapon, seat = local_weapon()
    if not weapon then
        if camera_session then restore_camera("Leave your seat • Return view.") end
        if reload_enabled then
            missing_weapon_since = missing_weapon_since or os.clock()
            if os.clock() - missing_weapon_since > 1 then
                extras_status.Text = "Waiting for weapon control seat • Auto reload still open."
            end
        end
        return
    end
    missing_weapon_since = nil
    local state, index = ammo_ui.weaponState(weapon)
    if not state or not state.weapons[index] then
        if reload_enabled then extras_status.Text = "Waiting for bullet information from the game" end
        return
    end
    local info = state.weapons[index]
    if info.chamber then
        preferred_shells[weapon] = info.chamber
        local key = shell_modules.ShellNames[info.chamber]
        shell_snapshots[weapon] = key and shell_modules[key]
    elseif info.reload then
        preferred_shells[weapon] = info.reload.shell
    end
    if not reload_enabled then return end
    if reload_seat ~= seat or reload_weapon ~= weapon then
        reload_weapon, reload_seat = weapon, seat
        last_load_request = 0
        last_feed_request = 0
    end
    local target_aircraft = tank_auto.enabled and tank_auto.tank_target and tank_auto.tank_target.Parent
        and (tostring(tank_auto.tank_target:GetAttribute("Type") or ""):lower() == "heli"
            or tostring(tank_auto.tank_target:GetAttribute("Type") or ""):lower() == "helicopter")
    local air_shell, air_score
    if target_aircraft then
        for id in pairs(state.configs[index].allowed) do
            local key = shell_modules.ShellNames[id]
            local shell = key and shell_modules[key]
            if shell and shell.Behavior == "Default"
                and (ammo_state.available(state, index, id) > 0
                    or info.chamber == id or info.reload and info.reload.shell == id) then
                local display = tostring(shell.DisplayType or ""):upper()
                local shell_type = tostring(shell.ShellType or ""):upper()
                local proximity = tank_auto.isAirProximity(shell)
                local explosive = shell.Classification == "Autocannon"
                    and (shell_type == "HE" or display:find("HE", 1, true))
                if proximity or explosive then
                    local score = (proximity and 20000 or 5000)
                        + (tonumber(shell.MuzzleSpeed) or 0) * 0.1
                        + (tonumber(shell.ExplosiveMass) or 0) * 10
                    if not air_score or score > air_score then
                        air_shell, air_score = id, score
                    end
                end
            end
        end
    end
    local desired_feed = air_shell
    if not target_aircraft and state.configs[index].dual and tank_auto.enabled
        and tank_auto.tank_target and tank_auto.tank_target.Parent then
        local armor_text = tostring(tank_auto.tank_target:GetAttribute("armourrange") or "")
        local low, high = armor_text:match("([%d%.]+)%s*,%s*([%d%.]+)")
        local armored = (tonumber(high) or tonumber(low) or 0) > 15
        local best_score = -math.huge
        for id in pairs(state.configs[index].allowed) do
            local key = shell_modules.ShellNames[id]
            local shell = key and shell_modules[key]
            if shell and shell.Behavior == "Default"
                and ammo_state.available(state, index, id) > 0 then
                local display = tostring(shell.DisplayType or ""):upper()
                local shell_type = tostring(shell.ShellType or ""):upper()
                if not display:find("SMOKE", 1, true) then
                    local score = armored and (tonumber(shell.InitialPen or shell.ShellMaxPen) or 0)
                        or (tonumber(shell.ExplosiveMass) or 0) * 1000
                    if armored and display:find("APFSDS", 1, true) then score += 300 end
                    if armored and shell_type == "HE" then score -= 250 end
                    if not armored and shell_type == "HE" then score += 200 end
                    if score > best_score then desired_feed, best_score = id, score end
                end
            end
        end
    end
    if desired_feed then
        preferred_shells[weapon] = desired_feed
        tank_auto.tank_ammo_choice = ammo_ui.shellName(desired_feed)
        if target_aircraft and info.reload and info.reload.shell ~= desired_feed
            and not state.configs[index].dual
            and os.clock() - last_feed_request > 1 then
            last_feed_request = os.clock()
            if ammo_ui.request(weapon, "cancelReload") then
                extras_status.Text = "Cancel current loading • Prepare ammunition for helicopter target."
            end
            return
        end
        if state.configs[index].dual and info.feed ~= desired_feed
            and os.clock() - last_feed_request > 1 then
            last_feed_request = os.clock()
            if tank_auto.release then tank_auto.release() end
            if ammo_ui.request(weapon, "selectFeed", desired_feed) then
                extras_status.Text = "Change bullets according to target •" .. ammo_ui.shellName(desired_feed)
            end
            return
        end
    end
    if info.chamber then
        if not camera_session then extras_status.Text = "Already packed •" .. ammo_ui.shellName(info.chamber) end
        return
    end
    if info.reload or (info.loadPendingUntil or 0) > workspace:GetServerTimeNow() then
        if not camera_session then extras_status.Text = "Ammunition is being reloaded according to the game's loading time." end
        return
    end
    if (info.magazine or 0) > 0 or info.broken or info.blocked or ammo_ui.reloadBlocked(weapon) then
        extras_status.Text = "Wait for the weapon to be ready to load."
        return
    end
    if os.clock() - last_load_request < 3 then return end
    local function available(id)
        return id and state.configs[index].allowed[id]
            and ammo_state.available(state, index, id) > 0
    end
    local shell_id = preferred_shells[weapon]
    if tank_auto.enabled and tank_auto.tank_target and tank_auto.tank_target.Parent then
        local armor_text = tostring(tank_auto.tank_target:GetAttribute("armourrange") or "")
        local low, high = armor_text:match("([%d%.]+)%s*,%s*([%d%.]+)")
        local armor = tonumber(high) or tonumber(low) or 0
        local general = tostring(tank_auto.tank_target:GetAttribute("VehicleGeneralClass") or ""):lower()
        local class = tostring(tank_auto.tank_target:GetAttribute("VehicleClass") or ""):lower()
        local soft = tank_auto.tank_target:GetAttribute("Wheeled") == true or armor <= 15
            or general:find("truck", 1, true) or general:find("car", 1, true)
            or class:find("rocket artillery", 1, true)
        local best, best_score = nil, -math.huge
        for id in pairs(state.configs[index].allowed) do
            local key = shell_modules.ShellNames[id]
            local shell = key and shell_modules[key]
            if available(id) and shell and shell.Behavior == "Default"
                and not shell.KSTAM and not shell.BoostTime then
                local display = tostring(shell.DisplayType or ""):upper()
                local shell_type = tostring(shell.ShellType or ""):upper()
                local pen = tonumber(shell.InitialPen or shell.ShellMaxPen) or 0
                local explosive = tonumber(shell.ExplosiveMass) or 0
                local score
                if target_aircraft and air_shell then
                    score = id == air_shell and 100000 or -math.huge
                elseif soft then
                    score = explosive * 1000 + (shell.Damage or 0) * 0.1
                    if display:find("HE", 1, true) or shell_type == "HE" then score += 200 end
                    if display:find("APFSDS", 1, true) or display:find("APDS", 1, true) then score -= 100 end
                else
                    score = pen
                    if display:find("APFSDS", 1, true) then score += 300 end
                    if display:find("APDS", 1, true) or display:find("APCR", 1, true) then score += 200 end
                    if display:find("HEAT", 1, true) then score += 150 end
                    if shell_type == "HE" then score -= 250 end
                end
                if score > best_score then best, best_score = id, score end
            end
        end
        if best then
            shell_id = best
            tank_auto.tank_ammo_choice = ammo_ui.shellName(best)
        end
    end
    if not shell_id then
        local settings = get_weapon()
        shell_id = settings and ammo_ui.shellNamed(weapon, settings.ammo_name)
    end
    local function tank_ammo(id)
        local key = id and shell_modules.ShellNames[id]
        local shell = key and shell_modules[key]
        local display = tostring(shell and shell.DisplayType or ""):upper()
        local shell_type = tostring(shell and shell.ShellType or ""):upper()
        if not shell or display:find("SMOKE", 1, true) or shell_type == "SMOKE" then return false end
        if tank_auto.tank_missile_active then
            return (shell.Behavior == "SACLOS" or shell.Behavior == "LGM") and shell.Turnrate
        end
        return shell.Behavior == "Default" and not shell.KSTAM
            and not shell.BoostTime and (shell.Classification == "Tank Cannon"
                or shell.Classification == "Howitzer"
                or shell.Classification == "Recoilless Gun"
                or shell.Classification == "Rocket"
                or shell.Classification == "Gun Launcher"
                or shell.Classification == "Mortar"
                or shell.Classification == "Grenade Launcher"
                or shell.Classification == "Autocannon"
                or shell.Classification == "Machine Gun")
    end
    if tank_auto.enabled and not tank_ammo(shell_id) then shell_id = nil end
    if not available(shell_id) then
        shell_id = nil
        local candidates = {}
        for id in pairs(state.configs[index].allowed) do
            if available(id) and (not tank_auto.enabled or tank_ammo(id)) then
                table.insert(candidates, id)
            end
        end
        table.sort(candidates)
        shell_id = candidates[1]
    end
    if not shell_id then
        extras_status.Text = "Waiting for spare ammo • Auto reload is still open."
        return
    end
    local refusal = ammo_state.reloadRefusal(state, index, shell_id, 0)
    if refusal then
        extras_status.Text = "Waiting to load •" .. tostring(refusal)
        return
    end
    preferred_shells[weapon] = shell_id
    last_load_request = os.clock()
    if ammo_ui.request(weapon, "load", shell_id) then
        extras_status.Text = "Send load command •" .. ammo_ui.shellName(shell_id)
    else
        extras_status.Text = "Wait for the ammunition system to receive the loading command."
    end
end

local function observe_shot(shot)
    if missile_mode.on_shot then missile_mode.on_shot(shot) end
    if tank_auto.on_shot then tank_auto.on_shot(shot) end
    if not follow_enabled or type(shot) ~= "table" or shot.replicate ~= true then return end
    local weapon, seat = local_weapon()
    local misc = shot.misc
    if not weapon or not misc or misc.weaponfolder ~= weapon then return end
    local id = tostring(shot.id)
    if seen_shots[id] then return end
    seen_shots[id] = os.clock()
    local shell = shell_snapshots[weapon]
    if not shell or typeof(shot.originpos) ~= "CFrame" or typeof(shot.direction) ~= "Vector3" then return end
    local speed = shell.MuzzleSpeed
    if type(speed) ~= "number" or shot.direction.Magnitude < 0.001 then return end
    shot_count += 1
    pending_shot = {weapon = weapon, seat = seat, origin = shot.originpos.Position,
        direction = shot.direction.Unit, speed = speed, received = os.clock(),
        model_name = shell.OverrideProjectileModel or "Tank_Projectile", lifetime = shell.Lifetime or 30}
end

local threads = ReplicatedStorage.PHRST.Threads
local watched_threads = {}
local function watch_thread(thread)
    local event = thread:FindFirstChild("Event")
    if event and event:IsA("BindableEvent") and not watched_threads[event] then
        watched_threads[event] = true
        table.insert(ballistic_connections, event.Event:Connect(function(shot)
            local ok, err = pcall(observe_shot, shot)
            if not ok then extras_status.Text = "Can't read bullet events •" .. tostring(err) end
        end))
    end
end
for _, thread in threads:GetChildren() do watch_thread(thread) end
table.insert(ballistic_connections, threads.ChildAdded:Connect(watch_thread))
table.insert(ballistic_connections, workspace.Terrain.ChildAdded:Connect(function(part)
    if part:IsA("BasePart") then
        recent_parts[part] = os.clock()
        if missile_mode.on_part then missile_mode.on_part(part) end
    end
end))

local function acquire_projectile()
    local now = os.clock()
    for id, timestamp in pairs(seen_shots) do if now - timestamp > 10 then seen_shots[id] = nil end end
    for part, timestamp in pairs(recent_parts) do
        if now - timestamp > 1 or not part.Parent then recent_parts[part] = nil end
    end
    local shot = pending_shot
    if not shot then return end
    local elapsed = now - shot.received
    if elapsed > 0.7 then
        pending_shot = nil
        extras_status.Text = "Unable to match projectile objects • Wait for next shot."
        return
    end
    local matches = {}
    for part, timestamp in pairs(recent_parts) do
        if timestamp >= shot.received - 0.15 and part.Name == shot.model_name and part.Parent == workspace.Terrain then
            local delta = part.Position - shot.origin
            local along = delta:Dot(shot.direction)
            local sideways = (delta - shot.direction * along).Magnitude
            if along > 0.1 and along < shot.speed * (elapsed + 0.15) + 10 and sideways < 6 then
                table.insert(matches, part)
            end
        end
    end
    if #matches == 1 then begin_camera(matches[1], shot) end
end

table.insert(ballistic_connections, RunService.Heartbeat:Connect(function()
    if not ballistic_alive then return end
    local ok, err = pcall(function()
        acquire_projectile()
        if os.clock() - last_extras_tick >= 0.1 then
            last_extras_tick = os.clock()
            observe_ammo()
        end
    end)
    if not ok then stop_extras() extras_status.Text = "Stop the auxiliary system •" .. tostring(err) end
end))
local extras_api = {set_reload = set_reload_enabled, set_follow = set_follow_enabled,
    status = function() return {reload = reload_enabled, follow = follow_enabled,
        camera_active = projectile_camera_active, shots = shot_count, followed = followed_count,
        text = extras_status.Text} end}


-- Luau, Roblox client, place 120925904082047 v44, PHRST SACLOS missile guidance.
missile_mode.missile_button = Instance.new("TextButton")
missile_mode.missile_button.Name = "MissileGuidance"
missile_mode.missile_button.Size = UDim2.fromOffset(166, 30)
missile_mode.missile_button.Position = UDim2.fromOffset(12, 443)
missile_mode.missile_button.BackgroundColor3 = Color3.fromRGB(45, 72, 91)
missile_mode.missile_button.TextColor3 = Color3.new(1, 1, 1)
missile_mode.missile_button.TextSize = 14
missile_mode.missile_button.Text = "Guided Missile • Close"
missile_mode.missile_button.Parent = panel
table.insert(collapsible, missile_mode.missile_button)
missile_mode.missile_corner = Instance.new("UICorner")
missile_mode.missile_corner.CornerRadius = UDim.new(0, 7)
missile_mode.missile_corner.Parent = missile_mode.missile_button
missile_mode.missile_status = Instance.new("TextLabel")
missile_mode.missile_status.Name = "MissileStatus"
missile_mode.missile_status.Size = UDim2.fromOffset(190, 30)
missile_mode.missile_status.Position = UDim2.fromOffset(182, 443)
missile_mode.missile_status.BackgroundTransparency = 1
missile_mode.missile_status.TextColor3 = Color3.fromRGB(132, 211, 242)
missile_mode.missile_status.TextSize = 12
missile_mode.missile_status.Text = "Pick a spot and shoot yourself."
missile_mode.missile_status.TextWrapped = true
missile_mode.missile_status.Parent = panel
table.insert(collapsible, missile_mode.missile_status)

missile_mode.missile_pending, missile_mode.missile_flight, missile_mode.missile_session = nil
missile_mode.missile_last_command = 0
missile_mode.missile_last_scan = 0
missile_mode.missile_target_height = 0
missile_mode.missile_obstacle_position = nil
missile_mode.missile_shot_count, missile_mode.missile_acquired_count = 0, 0
missile_mode.missile_last_report = nil
missile_mode.missile_shell_cache = {}
missile_mode.missile_aim_error = nil
missile_mode.missile_motion_target, missile_mode.missile_motion_position, missile_mode.missile_motion_time = nil
missile_mode.missile_target_velocity = Vector3.zero

local function get_missile_weapon()
    local weapon, seat, gunner = local_weapon()
    if not weapon then return nil, "Sit at the missile controls first." end
    local loaded = weapon:FindFirstChild("CurrentlyLoaded")
    local shell = loaded and shell_modules[weapon.Name .. ":" .. loaded.Value]
    if shell and (shell.Behavior == "SACLOS" or shell.Behavior == "LGM") then
        missile_mode.missile_shell_cache[weapon] = shell
    end
    if not shell and missile_mode.missile_flight and missile_mode.missile_flight.settings.weapon == weapon then
        shell = missile_mode.missile_flight.settings.shell
    end
    if not shell and missile_mode.missile_session and missile_mode.missile_session.weapon == weapon then
        shell = missile_mode.missile_session.shell
    end
    if not shell then shell = missile_mode.missile_shell_cache[weapon] end
    if not shell or (shell.Behavior ~= "SACLOS" and shell.Behavior ~= "LGM")
        or not shell.Turnrate then
        return nil, "Supports SACLOS/LGM missiles controlled from the turret."
    end
    local muzzle_ref = weapon:FindFirstChild("CurrentMuzzle") or weapon:FindFirstChild("Muzzle")
    local _, muzzle = unwrap_muzzle(muzzle_ref)
    if not muzzle then return nil, "The mouth of the missile's barrel was not found." end
    local vehicle = seat
    while vehicle and vehicle ~= workspace and not vehicle:FindFirstChild("Turrets") do
        vehicle = vehicle.Parent
    end
    return {weapon = weapon, seat = seat, gunner = gunner, shell = shell, muzzle = muzzle,
        vehicle = vehicle or seat.Parent.Parent}
end

local function release_missile_controls(message)
    missile_mode.missile_pending, missile_mode.missile_flight = nil, nil
    if missile_mode.missile_session then
        local session = missile_mode.missile_session
        missile_mode.missile_session = nil
        pcall(function()
            session.command:SetAttribute("type", "none")
            session.command.Value = Vector3.new(0, 0, os.clock())
            session.command:SetAttribute("type", session.old_type)
            local weapon, seat, gunner = local_weapon()
            local gui = LocalPlayer.PlayerGui:FindFirstChild("GunAim")
            if session.opened_scope and weapon == session.weapon and seat == session.seat
                and gunner and gui and gui.Aim.Visible then
                gunner.Mobile.Aim:Fire()
            end
        end)
    end
    if message then missile_mode.missile_status.Text = message end
end

local function set_missile_enabled(enabled)
    if enabled and tank_auto.stop and tank_auto.enabled then tank_auto.stop() end
    select_target(nil)
    missile_mode.enabled = enabled == true
    missile_mode.missile_button.Text = missile_mode.enabled and "Guided Missile • Open" or "Guided Missile • Close"
    release_missile_controls()
    if missile_mode.enabled then
        result_label.Text = "Missile guidance mode\nChoose a colored point on the map. Then press shoot yourself \n The system will raise the trajectory when it encounters an obstacle."
        set_follow_enabled(false)
        stop_auto_aim()
        aim_active = false
        missile_mode.missile_status.Text = "Choose a colored dot and shoot it yourself."
    else
        missile_mode.missile_status.Text = "The course has been stopped."
    end
end
table.insert(ballistic_connections, missile_mode.missile_button.Activated:Connect(function()
    set_missile_enabled(not missile_mode.enabled)
end))

function missile_mode.missile_visible_point(from, vehicle, target_model)
    if not target_model or not target_model:IsA("Model") then return nil end
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = {vehicle, target_model, LocalPlayer.Character}
    params.RespectCanCollide = true
    local candidates = {}
    local center = getModelPosition(target_model)
    if center then table.insert(candidates, center) end
    local box, size = target_model:GetBoundingBox()
    table.insert(candidates, box.Position + Vector3.yAxis * size.Y * 0.25)
    for _, part in ipairs(target_model:GetDescendants()) do
        if part:IsA("BasePart") and part.Size.Magnitude > 4 and part.Name ~= "Mass" then
            table.insert(candidates, part.Position)
            if #candidates >= 32 then break end
        end
    end
    for _, point in ipairs(candidates) do
        local delta = point - from
        if delta.Magnitude > 10 and not workspace:Raycast(from, delta, params) then
            return point
        end
    end
    return nil
end

local function terrain_clearance(from, target, vehicle, target_model)
    local delta = target - from
    local horizontal = Vector3.new(delta.X, 0, delta.Z)
    if horizontal.Magnitude < 10 then return nil end
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = {vehicle, LocalPlayer.Character, target_model}
    params.RespectCanCollide = true
    local direct = workspace:Raycast(from, delta, params)
    if not direct then return nil end
    local highest = math.max(from.Y, target.Y, direct.Position.Y)
    local scan_height = highest + 650
    for i = 1, 12 do
        local point = from + horizontal * (i / 13)
        local result = workspace:Raycast(Vector3.new(point.X, scan_height, point.Z),
            Vector3.new(0, -1200, 0), params)
        if result and result.Position.Y > highest then highest = result.Position.Y end
    end
    local margin = (direct.Position - from).Magnitude < 150 and 65 or 35
    return highest + margin, direct.Position
end

local function ensure_missile_scope(settings)
    if missile_mode.missile_session and missile_mode.missile_session.weapon == settings.weapon and missile_mode.missile_session.seat == settings.seat then
        return true
    end
    release_missile_controls()
    local operating = settings.gunner.Data:FindFirstChild("OperatingTurret")
    local gui = LocalPlayer.PlayerGui:FindFirstChild("GunAim")
    if not operating or operating.Value ~= settings.weapon.Parent.Parent or not gui then return false end
    local command = settings.gunner.Data.CmdAngle
    missile_mode.missile_session = {weapon = settings.weapon, seat = settings.seat, command = command,
        old_type = command:GetAttribute("type"), opened_scope = not gui.Aim.Visible,
        shell = settings.shell}
    if not gui.Aim.Visible then settings.gunner.Mobile.Aim:Fire() end
    return true
end

function missile_mode.missile_sight_frame(settings)
    local camera_ref = settings.muzzle:FindFirstChild("CamValue")
    local sight = camera_ref and camera_ref.Value
    if sight then
        local frame = sight.WorldCFrame
        local offset = sight.Parent and sight.Parent:GetAttribute("CamAngle")
        if typeof(offset) == "Vector3" then
            frame = frame * CFrame.Angles(offset.X, offset.Y, offset.Z)
        end
        return frame
    end
    local muzzle = settings.muzzle.CFrame
    return CFrame.lookAt(muzzle.Position, muzzle.Position - muzzle.LookVector, muzzle.UpVector)
end

function missile_mode.missile_axis_error(frame, point)
    local delta = point - frame.Position
    if delta.Magnitude < 0.001 then return 0, 0, 0 end
    local direction = frame:VectorToObjectSpace(delta.Unit)
    local yaw = math.atan2(direction.X, -direction.Z)
    local pitch = math.atan2(direction.Y,
        math.sqrt(direction.X * direction.X + direction.Z * direction.Z))
    return yaw, -pitch, math.deg(math.acos(math.clamp(-direction.Z, -1, 1)))
end

local function steer_to(settings, point)
    local yaw, pitch = missile_mode.missile_axis_error(missile_mode.missile_sight_frame(settings), point)
    if math.abs(yaw) < math.rad(0.05) then yaw = 0 end
    if math.abs(pitch) < math.rad(0.05) then pitch = 0 end
    local command = missile_mode.missile_session.command
    command:SetAttribute("type", "none")
    command.Value = Vector3.new(math.clamp(yaw, -0.035, 0.035),
        math.clamp(pitch, -0.035, 0.035), os.clock())
end

function missile_mode.missile_shot(shot)
    if not missile_mode.enabled or not selected_target or type(shot) ~= "table" or shot.replicate ~= true then return end
    local settings = get_missile_weapon()
    if not settings or not missile_mode.missile_session then return end
    local misc = shot.misc
    if not misc or misc.weaponfolder ~= settings.weapon then return end
    if typeof(shot.originpos) ~= "CFrame" or typeof(shot.direction) ~= "Vector3" then return end
    missile_mode.missile_shot_count += 1
    if tank_auto.tank_missile_active then
        tank_auto.missileLastLaunch = os.clock()
        tank_auto.missileReadySince = nil
    end
    local launch_point
    local target, target_model = target_position()
    if target then
        target = missile_mode.missile_visible_point(shot.originpos.Position, settings.vehicle, target_model) or target
        local height, obstacle = terrain_clearance(shot.originpos.Position, target,
            settings.vehicle, target_model)
        if height and obstacle then
            local horizontal = Vector3.new(target.X - shot.originpos.Position.X, 0,
                target.Z - shot.originpos.Position.Z)
            if horizontal.Magnitude > 1 then
                local beyond = obstacle + horizontal.Unit * 70
                launch_point = Vector3.new(beyond.X, height, beyond.Z)
            end
        end
    end
    missile_mode.missile_pending = {settings = settings, position = shot.originpos.Position,
        direction = shot.direction.Unit, received = os.clock(), model = settings.shell.OverrideProjectileModel,
        launch_point = launch_point}
    missile_mode.missile_status.Text = "Fired • The missile is being positioned."
end
missile_mode.on_shot = missile_mode.missile_shot

function missile_mode.missile_part(part)
    local shot = missile_mode.missile_pending
    if not shot or os.clock() - shot.received > 0.8 or part.Name ~= shot.model then return end
    local displacement = part.Position - shot.position
    if displacement:Dot(shot.direction) < -5 or displacement.Magnitude > 150 then return end
    missile_mode.missile_acquired_count += 1
    missile_mode.missile_flight = {part = part, settings = shot.settings, started = os.clock(),
        previous = part.Position, last_motion = os.clock(), closest = math.huge,
        obstacle_frames = 0, clear_frames = 0,
        launch_position = shot.position, launch_point = shot.launch_point,
        speed = nil, speed_sample_time = os.clock()}
    missile_mode.missile_pending = nil
    missile_mode.missile_status.Text = "Navigation force • + stop"
end
missile_mode.on_part = missile_mode.missile_part

local function update_missile()
    if not missile_mode.enabled then return end
    if not selected_target then
        release_missile_controls("Select a colored point to start.")
        return
    end
    local settings, reason = get_missile_weapon()
    if not settings then release_missile_controls(reason) return end
    if not ensure_missile_scope(settings) then
        missile_mode.missile_status.Text = "Waiting for turret alignment"
        return
    end
    local target, target_model = target_position()
    if not target then release_missile_controls("The target is gone.") return end
    local visible = missile_mode.missile_visible_point(settings.muzzle.Position, settings.vehicle, target_model)
    if visible then target = visible end
    local now = os.clock()
    if missile_mode.missile_pending then
        for part, timestamp in pairs(recent_parts) do
            if timestamp >= missile_mode.missile_pending.received - 0.2 and part.Parent == workspace.Terrain then
                missile_mode.missile_part(part)
                if missile_mode.missile_flight then break end
            end
        end
    end
    if missile_mode.missile_pending and now - missile_mode.missile_pending.received > 0.8 then
        missile_mode.missile_pending = nil
        missile_mode.missile_status.Text = "Can't find the missile • Keep aiming."
    end
    local from = settings.muzzle.Position
    if missile_mode.missile_flight then
        local flight = missile_mode.missile_flight
        if flight.settings.weapon ~= settings.weapon or not flight.part:IsDescendantOf(workspace)
            or now - flight.started > settings.shell.Lifetime + 1 then
            missile_mode.missile_last_report = {closest_studs = flight.closest, last_studs = (flight.previous - target).Magnitude,
                closest_position = flight.closest_position and tostring(flight.closest_position),
                closest_target = flight.closest_target and tostring(flight.closest_target),
                missile_speed = flight.speed, target_speed = missile_mode.missile_target_velocity.Magnitude,
                last_position = tostring(flight.previous), target_position = tostring(target),
                duration = now - flight.started, obstacle_frames = flight.obstacle_frames,
                clear_frames = flight.clear_frames}
            missile_mode.missile_flight = nil
            missile_mode.missile_status.Text = "Missile flight ended • Select another target"
        else
            local pos = flight.part.Position
            local movement = (pos - flight.previous).Magnitude
            if movement > 0.2 then flight.last_motion = now end
            local dt = now - flight.speed_sample_time
            if dt >= 0.02 and movement > 0.2 then
                local measured = movement / dt
                if measured < 3000 then
                    flight.speed = flight.speed and (flight.speed * 0.7 + measured * 0.3)
                        or measured
                end
            end
            if movement > 0.2 then flight.speed_sample_time = now end
            flight.previous = pos
            local distance_to_target = (pos - target).Magnitude
            if distance_to_target < flight.closest then
                flight.closest = distance_to_target
                flight.closest_position, flight.closest_target = pos, target
            end
            if now - flight.last_motion > 0.7 then
                missile_mode.missile_last_report = {closest_studs = flight.closest, last_studs = (pos - target).Magnitude,
                    closest_position = flight.closest_position and tostring(flight.closest_position),
                    closest_target = flight.closest_target and tostring(flight.closest_target),
                    missile_speed = flight.speed, target_speed = missile_mode.missile_target_velocity.Magnitude,
                    last_position = tostring(pos), target_position = tostring(target),
                    duration = now - flight.started, obstacle_frames = flight.obstacle_frames,
                    clear_frames = flight.clear_frames}
                missile_mode.missile_flight = nil
                missile_mode.missile_status.Text = "The missile has stopped."
            else
                from = pos
            end
        end
    end
    local velocity = Vector3.zero
    if selected_target:IsA("Player") then
        local root = selected_target.Character and selected_target.Character:FindFirstChild("HumanoidRootPart")
        if root then velocity = root.AssemblyLinearVelocity end
    elseif selected_target:IsA("Model") then
        local part = selected_target.PrimaryPart or selected_target:FindFirstChildWhichIsA("BasePart")
        if part then velocity = part.AssemblyLinearVelocity end
    end
    local motion_point = target_model and getModelPosition(target_model) or target
    if missile_mode.missile_motion_target ~= selected_target then
        missile_mode.missile_motion_target, missile_mode.missile_motion_position, missile_mode.missile_motion_time =
            selected_target, motion_point, now
        missile_mode.missile_target_velocity = velocity
    elseif now - missile_mode.missile_motion_time >= 0.1 then
        local measured = (motion_point - missile_mode.missile_motion_position) / (now - missile_mode.missile_motion_time)
        if measured.Magnitude < 300 then
            missile_mode.missile_target_velocity = missile_mode.missile_target_velocity:Lerp(measured, 0.35)
        end
        missile_mode.missile_motion_position, missile_mode.missile_motion_time = motion_point, now
    end
    velocity = missile_mode.missile_target_velocity * 0.75 + velocity * 0.25
    local observed_speed = missile_mode.missile_flight and missile_mode.missile_flight.speed
    local estimated_speed = observed_speed or settings.shell.MuzzleSpeed * 0.35
    local travel_time = math.clamp((target - from).Magnitude / math.max(estimated_speed, 100), 0, 8)
    local lead = velocity * travel_time
    if lead.Magnitude > 450 then lead = lead.Unit * 450 end
    -- Lead moving targets only a short distance; full time-of-flight lead can
    -- drive a SACLOS missile past the target when its turn rate is limited.
    local direct_guidance = tank_auto.tank_missile_active or settings.shell.Behavior == "LGM"
    local predicted_target = target + lead
    if direct_guidance then
        predicted_target = target
        if tank_auto.tank_missile_active and missile_mode.missile_flight and target_model then
            local _, size = target_model:GetBoundingBox()
            local radius = math.clamp(math.min(size.X, size.Y, size.Z) * 0.35, 2, 10)
            local short_lead = velocity * math.clamp(travel_time * 0.08, 0, 0.3)
            if short_lead.Magnitude > radius then
                short_lead = short_lead.Unit * radius
            end
            predicted_target += short_lead
        end
    end
    local guided_target = predicted_target
    if direct_guidance and not (tank_auto.tank_missile_active and missile_mode.missile_flight) then
        missile_mode.missile_target_height, missile_mode.missile_obstacle_position = nil, nil
    elseif now - missile_mode.missile_last_scan > 0.25 then
        missile_mode.missile_target_height, missile_mode.missile_obstacle_position = terrain_clearance(from,
            guided_target, settings.vehicle, target_model)
        missile_mode.missile_last_scan = now
    end
    local point = guided_target
    if missile_mode.missile_flight then
        if missile_mode.missile_target_height then missile_mode.missile_flight.obstacle_frames += 1
        else missile_mode.missile_flight.clear_frames += 1 end
    end
    if missile_mode.missile_target_height and missile_mode.missile_obstacle_position then
        local horizontal = Vector3.new(guided_target.X - from.X, 0, guided_target.Z - from.Z)
        if horizontal.Magnitude > 40 then
            local near_launch = not missile_mode.missile_flight and
                (missile_mode.missile_obstacle_position - from).Magnitude < 150
            local offset = near_launch and 70 or math.clamp(horizontal.Magnitude * 0.3, 250, 500)
            local beyond = missile_mode.missile_obstacle_position + horizontal.Unit * offset
            point = Vector3.new(beyond.X, math.max(missile_mode.missile_target_height, from.Y + 12), beyond.Z)
        end
        missile_mode.missile_status.Text = "Guiding above the obstacle • + Stop"
    elseif missile_mode.missile_flight then
        missile_mode.missile_status.Text = "Clear approach • Guiding toward target"
    end
    if missile_mode.missile_flight and missile_mode.missile_flight.launch_point
        and (from - missile_mode.missile_flight.launch_position).Magnitude < 120 then
        point = missile_mode.missile_flight.launch_point
        missile_mode.missile_status.Text = "Climbing over terrain • + Stop"
    end
    if not missile_mode.missile_flight and not missile_mode.missile_pending then
        local frame = missile_mode.missile_sight_frame(settings)
        local desired = point - frame.Position
        if desired.Magnitude > 1 then
            local _, _, error_angle = missile_mode.missile_axis_error(frame, point)
            missile_mode.missile_aim_error = error_angle
            missile_mode.missile_status.Text = missile_mode.missile_aim_error <= (tank_auto.tank_missile_active and 0.5 or 1.5)
                and "Ready to shoot • Line of sight is straight."
                or string.format("Wait for the turret to aim straight • %.1f°", missile_mode.missile_aim_error)
        end
    end
    if now - missile_mode.missile_last_command >= 0.1 then
        missile_mode.missile_last_command = now
        steer_to(settings, point)
    end
end

table.insert(ballistic_connections, RunService.Heartbeat:Connect(function()
    if not ballistic_alive or not missile_mode.enabled then return end
    local ok, err = pcall(update_missile)
    if not ok then release_missile_controls("Stop navigation •" .. tostring(err)) end
end))
missile_mode.stop = function() set_missile_enabled(false) end
missile_mode.set = set_missile_enabled
missile_mode.weapon = get_missile_weapon
missile_mode.clearance = terrain_clearance
missile_mode.axes = missile_mode.missile_axis_error
missile_mode.status = function()
    return {enabled = missile_mode.enabled, selected = selected_target and selected_target.Name,
        flying = missile_mode.missile_flight ~= nil, pending = missile_mode.missile_pending ~= nil, shots = missile_mode.missile_shot_count,
        acquired = missile_mode.missile_acquired_count, report = missile_mode.missile_last_report,
        aim_error = missile_mode.missile_aim_error,
        missile_speed = missile_mode.missile_flight and missile_mode.missile_flight.speed,
        target_speed = missile_mode.missile_target_velocity.Magnitude,
        current_distance = missile_mode.missile_flight and missile_mode.missile_flight.closest,
        text = missile_mode.missile_status.Text}
end
missile_mode.autoStart = function(target)
    missile_mode.enabled = true
    if selected_target ~= target then
        select_target(target)
        missile_mode.missile_aim_error = nil
        tank_auto.missileReadySince = nil
    end
    missile_mode.missile_button.Text = "Missile guidance • Auto"
    return get_missile_weapon()
end
missile_mode.autoReady = function()
    return missile_mode.enabled and not missile_mode.missile_pending and not missile_mode.missile_flight
        and missile_mode.missile_aim_error and missile_mode.missile_aim_error <= 0.5
end
missile_mode.autoBusy = function()
    return missile_mode.missile_pending ~= nil or missile_mode.missile_flight ~= nil
end
missile_mode.autoStop = function()
    missile_mode.enabled = false
    missile_mode.missile_aim_error = nil
    tank_auto.missileReadySince = nil
    missile_mode.missile_button.Text = "Missile guidance • Off"
    release_missile_controls()
end


tank_auto.tank_button = Instance.new("TextButton")
tank_auto.tank_button.Name = "TankAutoFire"
tank_auto.tank_button.Size = UDim2.fromOffset(166, 30)
tank_auto.tank_button.Position = UDim2.fromOffset(12, 483)
tank_auto.tank_button.BackgroundColor3 = Color3.fromRGB(65, 79, 46)
tank_auto.tank_button.TextColor3 = Color3.new(1, 1, 1)
tank_auto.tank_button.TextSize = 14
tank_auto.tank_button.Text = "Tank auto fire • Off"
tank_auto.tank_button.Parent = panel
table.insert(collapsible, tank_auto.tank_button)
tank_auto.tank_corner = Instance.new("UICorner")
tank_auto.tank_corner.CornerRadius = UDim.new(0, 7)
tank_auto.tank_corner.Parent = tank_auto.tank_button
tank_auto.tank_status = Instance.new("TextLabel")
tank_auto.tank_status.Size = UDim2.fromOffset(190, 42)
tank_auto.tank_status.Position = UDim2.fromOffset(182, 480)
tank_auto.tank_status.BackgroundTransparency = 1
tank_auto.tank_status.TextColor3 = Color3.fromRGB(191, 226, 151)
tank_auto.tank_status.TextSize = 12
tank_auto.tank_status.TextWrapped = true
tank_auto.tank_status.Text = "Search for tank targets • Close"
tank_auto.tank_status.Parent = panel
table.insert(collapsible, tank_auto.tank_status)

tank_auto.tank_solution, tank_auto.tank_last_scan, tank_auto.tank_last_shot, tank_auto.tank_ready_since = nil
tank_auto.tank_last_heli_scan = 0
tank_auto.tank_target_lost_since = nil
tank_auto.tank_reload_before, tank_auto.tank_shots = false, 0
tank_auto.observedRounds = 0
tank_auto.fireWeapon = nil
tank_auto.tank_stalled_since, tank_auto.tank_blocked = nil, {}
tank_auto.tank_crew_cleared = setmetatable({}, {__mode = "k"})
tank_auto.tank_best_error = math.huge
tank_auto.tank_firing_table = require(ReplicatedStorage.PHRST.Shells.FiringTable)
tank_auto.tank_shell_cache = {}
tank_auto.tank_last_switch = 0
tank_auto.tank_near_heli = nil
tank_auto.TANK_MG_HELI_RANGE = 1800
tank_auto.TANK_MG_HELI_FLIGHT = 0.9
tank_auto.tank_heli_fallback_cache = setmetatable({}, {__mode = "k"})
function tank_auto.tank_shell_rank(shell)
    if not shell or shell.Behavior ~= "Default" or shell.KSTAM or shell.BoostTime
        or type(shell.MuzzleSpeed) ~= "number" then return 0 end
    local display = tostring(shell.DisplayType or ""):upper()
    local shell_type = tostring(shell.ShellType or ""):upper()
    if display:find("SMOKE", 1, true) or shell_type == "SMOKE" then return 0 end
    -- Tank cannons remain valid against vehicles; the sustained-fire rule applies to helicopters.
    if shell.Classification == "Machine Gun" then
        if tank_auto.tank_target and Players:GetPlayerFromCharacter(tank_auto.tank_target) then return 6 end
        return 1
    end
    if shell.Classification == "Grenade Launcher" or shell.Classification == "Mortar" then return 2 end
    if shell.Classification == "Recoilless Gun" then return 3 end
    if shell.Classification == "Rocket" then return 3 end
    if shell.Classification == "Tank Cannon" or shell.Classification == "Howitzer"
        or shell.Classification == "Gun Launcher" then return 4 end
    if shell.Classification == "Autocannon" then return 5 end
    return 0
end
tank_auto.airProximityForWeapon = function(weapon)
    local state, index = ammo_ui.weaponState(weapon)
    local config = state and index and state.configs[index]
    local info = state and index and state.weapons[index]
    if not config or not info then return nil end
    local best, best_speed = nil, -math.huge
    for id in pairs(config.allowed) do
        local key = shell_modules.ShellNames[id]
        local shell = key and shell_modules[key]
        if tank_auto.isAirProximity(shell)
            and (ammo_state.available(state, index, id) > 0
                or info.chamber == id or info.reload and info.reload.shell == id)
            and shell.MuzzleSpeed > best_speed then
            best, best_speed = shell, shell.MuzzleSpeed
        end
    end
    return best
end
function tank_auto.tank_weapon_has_ammo(weapon)
    local state, index = ammo_ui.weaponState(weapon)
    if not state or not index or not state.weapons[index] then return false end
    local info = state.weapons[index]
    local loaded = weapon:FindFirstChild("CurrentlyLoaded")
    local loaded_shell = loaded and shell_modules[weapon.Name .. ":" .. loaded.Value]
    if info.chamber and tank_auto.tank_shell_rank(loaded_shell) > 0 then return true end
    if info.reload and info.reload.shell then
        local key = shell_modules.ShellNames[info.reload.shell]
        if key and tank_auto.tank_shell_rank(shell_modules[key]) > 0 then return true end
    end
    if (info.magazine or 0) > 0 and tank_auto.tank_shell_rank(loaded_shell) > 0 then return true end
    local config = state.configs[index]
    for id in pairs(config and config.allowed or {}) do
        local key = shell_modules.ShellNames[id]
        local shell = key and shell_modules[key]
        if tank_auto.tank_shell_rank(shell) > 0 and ammo_state.available(state, index, id) > 0 then
            return true
        end
    end
    return false
end
function tank_auto.tank_shell_for(weapon)
    local loaded = weapon:FindFirstChild("CurrentlyLoaded")
    local active = loaded and shell_modules[weapon.Name .. ":" .. loaded.Value]
    if tank_auto.tank_shell_rank(active) > 0 then
        tank_auto.tank_shell_cache[weapon] = active
        return active, tank_auto.tank_shell_rank(active)
    end
    local remembered = shell_snapshots[weapon] or tank_auto.tank_shell_cache[weapon]
    if tank_auto.tank_shell_rank(remembered) > 0 then return remembered, tank_auto.tank_shell_rank(remembered) end
    local best, rank = nil, 0
    local prefix = weapon.Name .. ":"
    for key, shell in pairs(shell_modules) do
        if type(key) == "string" and key:sub(1, #prefix) == prefix then
            local candidate_rank = tank_auto.tank_shell_rank(shell)
            if candidate_rank > rank then best, rank = shell, candidate_rank end
        end
    end
    if best then tank_auto.tank_shell_cache[weapon] = best end
    return best, rank
end
function tank_auto.tank_settings()
    local character = LocalPlayer.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    local seat = humanoid and humanoid.SeatPart
    if not seat then return nil, "Sit in the tank shooting position first." end
    local vehicle = seat.Parent
    while vehicle and vehicle ~= workspace and not vehicle:FindFirstChild("Turrets") do
        vehicle = vehicle.Parent
    end
    if not vehicle or vehicle == workspace then return nil, "The tank was not found." end
    local gunner = game:GetService("ReplicatedFirst").NewGuiData.Gunner
    local selected = gunner.Weapons.Data.CurrentlySelected.Value
    local weapon, rank = nil, 0
    local machine_gun, has_autocannon = nil, false
    local proxy_weapon, proxy_shell
    for _, turret in ipairs(vehicle.Turrets:GetChildren()) do
        local control = turret:FindFirstChild("Control")
        local weapons = turret:FindFirstChild("Weapons")
        if control and control.Value == seat and weapons then
            for _, candidate in ipairs(weapons:GetChildren()) do
                local candidate_shell, candidate_rank = tank_auto.tank_shell_for(candidate)
                if candidate_rank > 0 and tank_auto.tank_weapon_has_ammo(candidate) then
                    local candidate_proxy = tank_auto.airProximityForWeapon(candidate)
                    if candidate_proxy and (not proxy_shell
                        or candidate_proxy.MuzzleSpeed > proxy_shell.MuzzleSpeed) then
                        proxy_weapon, proxy_shell = candidate, candidate_proxy
                    end
                    if candidate_shell.Classification == "Autocannon" then
                        has_autocannon = true
                    elseif candidate_shell.Classification == "Machine Gun" then
                        machine_gun = candidate
                    end
                    if candidate_rank > rank then
                        weapon, rank = candidate, candidate_rank
                    end
                end
            end
        end
    end
    local heli_fallback = not has_autocannon and machine_gun
        and tank_auto.tank_near_heli(vehicle, machine_gun)
    if heli_fallback and not proxy_weapon then weapon = machine_gun end
    local target_type = tank_auto.tank_target and tostring(tank_auto.tank_target:GetAttribute("Type") or ""):lower()
    if proxy_weapon and (target_type == "heli" or target_type == "helicopter"
        or not tank_auto.tank_target and rank <= 4) then
        weapon = proxy_weapon
    end
    if not weapon then return nil, "This seat does not have a supporting main gun." end
    if selected ~= weapon then
        if os.clock() - tank_auto.tank_last_switch > 1 then
            tank_auto.tank_last_switch = os.clock()
            gunner.Weapons.Data.Switch:Fire(weapon)
        end
        return nil, "Selecting main gun •" .. weapon.Name
    end
    local shell = tank_auto.tank_shell_for(weapon)
    local loaded = weapon:FindFirstChild("CurrentlyLoaded")
    local chamber_shell = loaded and shell_modules[weapon.Name .. ":" .. loaded.Value]
    if chamber_shell and tank_auto.tank_shell_rank(chamber_shell) == 0 then
        return nil, "Wait for the main gun's normal projectile."
    end
    local origin, muzzle = unwrap_muzzle(weapon:FindFirstChild("CurrentMuzzle") or weapon:FindFirstChild("Muzzle"))
    if not origin then return nil, "No barrel found" end
    local gravity = shell.Gravity or -global_constants.mtostud(global_constants.ProjectileGravity)
    if gravity >= 0 then return nil, "Gravity value not supported" end
    return {weapon=weapon, seat=seat, gunner=gunner, model=vehicle,
        shell=shell, origin=origin, muzzle=muzzle, speed=shell.MuzzleSpeed,
        gravity=gravity, heliFallback=heli_fallback ~= nil and heli_fallback ~= false,
        infantryAutoFallback=has_autocannon and machine_gun == nil,
        airProxyShell=weapon == proxy_weapon and proxy_shell or nil}
end
function tank_auto.tank_tree(hit)
    local node = hit
    while node and node ~= workspace do
        local name = node.Name:lower()
        if name:find("tree", 1, true) or name:find("leaf", 1, true)
            or name:find("foliage", 1, true) or name:find("bush", 1, true)
            or name:find("tree", 1, true) then return node end
        node = node.Parent
    end
end
function tank_auto.tank_clear(settings, target_model, solution)
    -- The target can move well clear of its current position during flight.
    -- Test the route to its predicted position against terrain and other vehicles.
    local ignored = {settings.model, target_model, LocalPlayer.Character}
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.RespectCanCollide = true
    local previous = settings.origin
    for _, step in ipairs(solution.points) do
        local position = settings.origin + solution.direction * step.x + Vector3.yAxis * step.y
        local segment = position - previous
        if segment.Magnitude > 0.001 then
            for _ = 1, 16 do
                params.FilterDescendantsInstances = ignored
                local hit = workspace:Raycast(previous, segment, params)
                if not hit then break end
                if (hit.Position - solution.predicted).Magnitude
                    <= math.max(solution.radius + 2, 4) then
                    return true
                end
                local tree = tank_auto.tank_tree(hit.Instance)
                if not tree then return false end
                table.insert(ignored, tree)
            end
        end
        previous = position
    end
    return true
end
function tank_auto.tank_countdown(model)
    if not model then return false end
    for key, value in pairs(model:GetAttributes()) do
        local name = tostring(key):lower()
        if (name:find("countdown", 1, true) or name:find("destructiontimer", 1, true)
            or name:find("explosiontimer", 1, true) or name:find("burntimer", 1, true))
            and type(value) == "number" and value > 0 then
            return true
        end
    end
    for _, item in ipairs(model:GetDescendants()) do
        local name = item.Name:lower()
        local raw_value = item:IsA("ValueBase") and item.Value or nil
        local numeric_value = type(raw_value) == "number" and raw_value
            or (type(raw_value) == "string" and tonumber(raw_value))
        if item:IsA("ValueBase") and (name:find("countdown", 1, true)
            or name:find("destructiontimer", 1, true) or name:find("explosiontimer", 1, true)
            or name:find("burntimer", 1, true)) and numeric_value and numeric_value > 0 then
            return true
        end
        if item:IsA("TextLabel") or item:IsA("TextButton") then
            local label, value = name .. " " .. item.Text:lower(), item.Text:lower()
            if (label:find("countdown", 1, true) or label:find("explode", 1, true)
                or label:find("detonat", 1, true) or label:find("burning", 1, true))
                and value:match("%d+") then
                return true
            end
        end
    end
    return false
end
function tank_auto.tank_alive(model)
    local player = model and Players:GetPlayerFromCharacter(model)
    if player then
        local humanoid = model:FindFirstChildOfClass("Humanoid")
        return humanoid ~= nil and humanoid.Health > 0 and humanoid.SeatPart == nil
            and player.TeamColor ~= LocalPlayer.TeamColor
    end
    if not model or not model.Parent or model:GetAttribute("Exploded") then return false end
    local occupied = model:GetAttribute("Occupied")
    if occupied == false then
        tank_auto.tank_crew_cleared[model] = true
        return false
    elseif occupied == true then
        tank_auto.tank_crew_cleared[model] = nil
    elseif tank_auto.tank_crew_cleared[model] then
        return false
    end
    if tank_auto.tank_countdown(model) then
        tank_auto.tank_blocked[model] = os.clock() + 5
        return false
    end
    return tostring(model:GetAttribute("Team")) ~= tostring(LocalPlayer.TeamColor)
end
function tank_auto.tank_is_heli(model)
    local kind = model and tostring(model:GetAttribute("Type") or ""):lower()
    return kind == "heli" or kind == "helicopter"
end
function tank_auto.tank_elevation_reachable(settings, angle)
    local turret = settings.weapon.Parent and settings.weapon.Parent.Parent
    local info = turret and turret:FindFirstChild("TurretInfo")
    if not info then return true end
    local ok, config = pcall(require, info)
    local vertical = ok and config and config.anglelimits and config.anglelimits.vertical
    if type(vertical) ~= "table" then return true end
    local low, high = tonumber(vertical[1]), tonumber(vertical[2])
    local degrees = math.deg(angle)
    return (not low or degrees >= low + 1) and (not high or degrees <= high - 1)
end
tank_auto.tank_near_heli = function(vehicle, weapon)
    local now = os.clock()
    local cached = tank_auto.tank_heli_fallback_cache[vehicle]
    if cached and cached.weapon == weapon and now - cached.time < 0.25 then
        return cached.target
    end
    local origin = unwrap_muzzle(weapon:FindFirstChild("CurrentMuzzle")
        or weapon:FindFirstChild("Muzzle"))
    local folder = workspace:FindFirstChild("SpawnedVehicles")
    if not origin or not folder then return nil end
    for _, model in ipairs(folder:GetChildren()) do
        if model:IsA("Model") and tank_auto.tank_is_heli(model) and tank_auto.tank_alive(model)
            and (tank_auto.tank_blocked[model] or 0) < os.clock() then
            local point = getModelPosition(model)
            local offset = point and point - origin
            local distance = offset and offset.Magnitude
            if distance and distance >= 50 and distance <= tank_auto.TANK_MG_HELI_RANGE then
                local horizontal = Vector3.new(offset.X, 0, offset.Z).Magnitude
                local angle = math.atan2(offset.Y, horizontal)
                if tank_auto.tank_elevation_reachable({weapon=weapon}, angle) then
                    local ignored = {vehicle, model, LocalPlayer.Character}
                    local params = RaycastParams.new()
                    params.FilterType = Enum.RaycastFilterType.Exclude
                    params.RespectCanCollide = true
                    local clear = true
                    for _ = 1, 8 do
                        params.FilterDescendantsInstances = ignored
                        local hit = workspace:Raycast(origin, offset, params)
                        if not hit then break end
                        local tree = tank_auto.tank_tree(hit.Instance)
                        if not tree then clear = false break end
                        table.insert(ignored, tree)
                    end
                    if clear then
                        tank_auto.tank_heli_fallback_cache[vehicle] = {weapon=weapon, time=now,
                            target=model}
                        return model
                    end
                end
            end
        end
    end
    tank_auto.tank_heli_fallback_cache[vehicle] = {weapon=weapon, time=now}
end
function tank_auto.tank_missile_candidate(target, conventional)
    if not target or Players:GetPlayerFromCharacter(target) or not tank_auto.tank_alive(target) then return nil end
    local vehicle_type = tostring(target:GetAttribute("Type") or ""):lower()
    if vehicle_type == "heli" or vehicle_type == "helicopter" or vehicle_type == "aircraft" then return nil end
    local character = LocalPlayer.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    local seat = humanoid and humanoid.SeatPart
    local vehicle = seat
    while vehicle and vehicle ~= workspace and not vehicle:FindFirstChild("Turrets") do
        vehicle = vehicle.Parent
    end
    if not vehicle or vehicle == workspace then return nil end
    local point = getModelPosition(target)
    if not point then return nil end
    local armor_text = tostring(target:GetAttribute("armourrange") or "")
    local low, high = armor_text:match("([%d%.]+)%s*,%s*([%d%.]+)")
    local armor = tonumber(high) or tonumber(low) or 0
    local gun_pen = conventional and tonumber(conventional.shell.InitialPen
        or conventional.shell.ShellMaxPen) or 0
    if conventional and (armor == 0 or gun_pen >= armor * 0.9) then return nil end
    for _, turret in ipairs(vehicle.Turrets:GetChildren()) do
        local control, weapons = turret:FindFirstChild("Control"), turret:FindFirstChild("Weapons")
        if control and control.Value == seat and weapons then
            for _, weapon in ipairs(weapons:GetChildren()) do
                local state, index = ammo_ui.weaponState(weapon)
                local config = state and index and state.configs[index]
                local info = state and index and state.weapons[index]
                if config and info then
                    for id in pairs(config.allowed) do
                        local key = shell_modules.ShellNames[id]
                        local shell = key and shell_modules[key]
                        if shell and (shell.Behavior == "SACLOS" or shell.Behavior == "LGM")
                            and shell.Turnrate
                            and (not info.chamber or info.chamber == id)
                            and (info.chamber == id or info.reload and info.reload.shell == id
                                or ammo_state.available(state, index, id) > 0) then
                            local _, muzzle = unwrap_muzzle(weapon:FindFirstChild("CurrentMuzzle")
                                or weapon:FindFirstChild("Muzzle"))
                            if muzzle and (point - muzzle.Position).Magnitude < 6000 then
                                if missile_mode.missile_visible_point(muzzle.Position, vehicle, target) then
                                    return weapon, shell, id
                                end
                            end
                        end
                    end
                end
            end
        end
    end
end
tank_auto.tank_motion_cache = setmetatable({}, {__mode = "k"})
function tank_auto.tank_motion(model, part, target)
    local velocity = part and part.AssemblyLinearVelocity or Vector3.zero
    if part and target then
        local ok, at_point = pcall(part.GetVelocityAtPosition, part, target)
        if ok and typeof(at_point) == "Vector3" then velocity = at_point end
    end
    local position = target or (part and part.Position)
    local now = os.clock()
    local key = part or model
    local record = tank_auto.tank_motion_cache[key]
    if not record then
        record = {time=now, velocity=velocity, position=position, positionTime=now,
            acceleration=Vector3.zero}
        tank_auto.tank_motion_cache[key] = record
    elseif now - record.time >= 0.06 then
        local dt = now - record.time
        if dt < 0.6 then
            if position and record.position then
                local moved = position - record.position
                local sample_time = now - record.positionTime
                -- Remote positions can stay unchanged for several frames, then jump
                -- when a network update arrives. Measure across the full interval.
                if moved.Magnitude > 0.05 and sample_time >= 0.04 then
                    local measured = moved / sample_time
                    if measured.Magnitude < 300 then
                        velocity = velocity.Magnitude > 0.5
                            and velocity:Lerp(measured, 0.5)
                            or record.velocity:Lerp(measured, 0.6)
                    end
                    record.position, record.positionTime = position, now
                elseif sample_time < 0.3 and velocity.Magnitude < 0.5 then
                    velocity = record.velocity * 0.96
                elseif sample_time >= 0.3 and velocity.Magnitude < 0.5 then
                    velocity = record.velocity * 0.6
                    record.position, record.positionTime = position, now
                end
            end
            local sampled = (velocity - record.velocity) / dt
            if sampled.Magnitude < 35 then
                record.acceleration = record.acceleration:Lerp(sampled, 0.35)
            else
                record.acceleration *= 0.5
            end
        else
            record.acceleration = Vector3.zero
            record.position, record.positionTime = position, now
        end
        record.time, record.velocity = now, velocity
    else
        velocity = record.velocity
    end
    return velocity, record.acceleration
end
function tank_auto.tank_solve_point(settings, model, target, radius, aim_part)
    radius = radius or 1.25
    if not target then return nil, "position" end
    local part = aim_part or model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
    local velocity, acceleration = tank_auto.tank_motion(model, part, target)
    local firing_point, time = tank_auto.tank_firing_table.solve(settings.shell, settings.origin, target, velocity)
    if not firing_point then return nil, "ballistic" end
    if not time or settings.shell.Lifetime and time >= settings.shell.Lifetime then
        return nil, "range"
    end
    if acceleration.Magnitude > 1 and time then
        local correction = acceleration * math.min(time * 0.5, 1.2)
        if correction.Magnitude > 15 then correction = correction.Unit * 15 end
        local adjusted = velocity + correction
        local second_point, second_time = tank_auto.tank_firing_table.solve(
            settings.shell, settings.origin, target, adjusted)
        if second_point then
            firing_point, time, velocity = second_point, second_time, adjusted
        end
    end
    local aim = firing_point - settings.origin
    if aim.Magnitude < 1 then return nil, "aim" end
    local horizontal = Vector3.new(aim.X, 0, aim.Z)
    if horizontal.Magnitude < 1 then return nil, "horizontal" end
    local angle = math.atan2(aim.Y, horizontal.Magnitude)
    if tank_auto.tank_is_heli(model) and not tank_auto.tank_elevation_reachable(settings, angle) then
        return nil, "elevation"
    end
    local direction = horizontal.Unit
    local predicted = target + velocity * time
    local distance = Vector3.new(predicted.X - settings.origin.X, 0,
        predicted.Z - settings.origin.Z).Magnitude
    local height, _, points = trace_angle(settings, angle, distance, true)
    local residual = height and math.abs(height - (predicted.Y - settings.origin.Y)) or math.huge
    if not points or not height or residual > radius * 0.5 then
        return nil, "trace"
    end
    local solution = {angle=angle, direction=direction, points=points, time=time,
        targetPoint=target, predicted=predicted, radius=radius, residual=residual,
        solvedAt=os.clock(), velocity=velocity}
    if tank_auto.tank_clear(settings, model, solution) then return solution end
    return nil, "blocked"
end
tank_auto.tank_point_cache = setmetatable({}, {__mode = "k"})
tank_auto.tank_preferred_part = setmetatable({}, {__mode = "k"})
function tank_auto.tank_solve(settings, model)
    local heli = tank_auto.tank_is_heli(model)
    local solve_settings = settings
    if heli and settings.airProxyShell and settings.airProxyShell ~= settings.shell then
        solve_settings = table.clone(settings)
        solve_settings.shell = settings.airProxyShell
        solve_settings.speed = settings.airProxyShell.MuzzleSpeed
        solve_settings.gravity = settings.airProxyShell.Gravity or settings.gravity
    end
    if Players:GetPlayerFromCharacter(model)
        and settings.shell.Classification ~= "Machine Gun"
        and settings.shell.Classification ~= "Autocannon" then
        return nil, "automatic gun required"
    end
    if heli and not settings.airProxyShell
        and settings.shell.Classification ~= "Autocannon" then
        if settings.shell.Classification ~= "Machine Gun" or not settings.heliFallback then
            return nil, "automatic gun only"
        end
        local point = getModelPosition(model)
        if not point or (point - settings.origin).Magnitude > tank_auto.TANK_MG_HELI_RANGE then
            return nil, "machine gun range"
        end
    end
    if settings.shell.Classification == "Machine Gun"
        and not heli and not Players:GetPlayerFromCharacter(model) then
        return nil, "infantry only"
    end
    local solution
    local parts = tank_auto.tank_point_cache[model]
    if not parts then
        parts = {}
        for _, part in ipairs(model:GetDescendants()) do
            if part:IsA("BasePart") and part.Size.Magnitude > 4
                and part.Name ~= "Mass" then
                table.insert(parts, part)
            end
        end
        table.sort(parts, function(a,b)
            if a.CanCollide ~= b.CanCollide then return a.CanCollide end
            local as, bs = a.Size, b.Size
            return as.X * as.Y * as.Z > bs.X * bs.Y * bs.Z
        end)
        tank_auto.tank_point_cache[model] = parts
    end
    local preferred = tank_auto.tank_preferred_part[model]
    if preferred and preferred:IsDescendantOf(model) then
        local size = preferred.Size
        local dimensions = {size.X, size.Y, size.Z}
        table.sort(dimensions)
        local radius = tank_auto.tank_is_heli(model)
            and math.clamp(dimensions[2] * 0.45, 2, 12)
            or math.clamp(dimensions[2] * 0.4, 0.75, 7)
        solution = tank_auto.tank_solve_point(solve_settings, model, preferred.Position, radius, preferred)
        if solution and (not heli or settings.shell.Classification ~= "Machine Gun"
            or solution.time <= tank_auto.TANK_MG_HELI_FLIGHT) then return solution end
    end
    local checked = 0
    for _, part in ipairs(parts) do
        if part.Parent and part ~= preferred then
            checked += 1
            local size = part.Size
            local dimensions = {size.X, size.Y, size.Z}
            table.sort(dimensions)
            local radius = tank_auto.tank_is_heli(model)
                and math.clamp(dimensions[2] * 0.45, 2, 12)
                or math.clamp(dimensions[2] * 0.4, 0.75, 7)
            solution = tank_auto.tank_solve_point(solve_settings, model, part.Position, radius, part)
            if solution and (not heli or settings.shell.Classification ~= "Machine Gun"
                or solution.time <= tank_auto.TANK_MG_HELI_FLIGHT) then
                tank_auto.tank_preferred_part[model] = part
                return solution
            end
            if checked >= 18 then break end
        end
    end
    solution = tank_auto.tank_solve_point(solve_settings, model, getModelPosition(model))
    if solution and (not heli or settings.shell.Classification ~= "Machine Gun"
        or solution.time <= tank_auto.TANK_MG_HELI_FLIGHT) then return solution end
    tank_auto.tank_preferred_part[model] = nil
    return nil, "blocked"
end
tank_auto.tank_held_shoot = nil
tank_auto.tank_missile_weapon = nil
tank_auto.tank_last_flight = nil
tank_auto.tank_release_at = nil
tank_auto.tank_pending_flights = {}
tank_auto.scanCursor = 1
tank_auto.scanRetry = setmetatable({}, {__mode = "k"})
tank_auto.scanPending = false
tank_auto.scanLastMs = 0
tank_auto.scanAttempts = 0
-- The thread event confirms a round was created; a trigger hold alone does not.
tank_auto.on_shot = function(shot)
    if not tank_auto.enabled or type(shot) ~= "table" or shot.replicate ~= true then return end
    local misc = shot.misc
    if not tank_auto.fireWeapon or not misc
        or misc.weaponfolder ~= tank_auto.fireWeapon then return end
    if not tank_auto.tank_held_shoot and os.clock() - (tank_auto.tank_last_shot or 0) > 1 then return end
    tank_auto.observedRounds += 1
end
function tank_auto.tank_release_fire()
    tank_auto.tank_release_at = nil
    if tank_auto.tank_held_shoot then
        pcall(function() tank_auto.tank_held_shoot:Fire("Release") end)
        tank_auto.tank_held_shoot = nil
    end
end
tank_auto.release = tank_auto.tank_release_fire
function tank_auto.tank_find(settings)
    local folder = workspace:FindFirstChild("SpawnedVehicles")
    if not folder then return nil end
    local options = {}
    for _, model in ipairs(folder:GetChildren()) do
        if model:IsA("Model") and model:GetAttribute("Team") and tank_auto.tank_alive(model)
            and (tank_auto.tank_blocked[model] or 0) < os.clock() then
            local position = getModelPosition(model)
            local distance = position and (position - settings.origin).Magnitude
            if distance and distance > 80 and distance < 10000 then
                table.insert(options, {model=model, distance=distance,
                    sortDistance=(settings.heliFallback or settings.airProxyShell)
                        and tank_auto.tank_is_heli(model)
                        and distance - 6000 or nil})
            end
        end
    end
    for _, player in ipairs(Players:GetPlayers()) do
        local character = player.Character
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        local root = character and character:FindFirstChild("HumanoidRootPart")
        local distance = root and (root.Position - settings.origin).Magnitude
        if player ~= LocalPlayer and player.TeamColor ~= LocalPlayer.TeamColor
            and humanoid and humanoid.Health > 0 and humanoid.SeatPart == nil
            and distance and distance >= 20 and distance <= 1800 then
            table.insert(options, {model=character, distance=distance, infantry=true,
                -- Keep armour ahead of infantry when a cannon is selected. The
                -- machine gun solver rejects vehicles and still takes infantry.
                sortDistance=(settings.shell.Classification == "Machine Gun"
                    and not settings.heliFallback
                    or settings.infantryAutoFallback)
                    and distance - 1900 or distance + 6000})
        end
    end
    table.sort(options, function(a,b)
        return (a.sortDistance or a.distance) < (b.sortDistance or b.distance)
    end)
    if #options == 0 then
        tank_auto.scanPending = false
        return nil
    end
    local first = (tank_auto.scanCursor - 1) % #options + 1
    local budget = math.min(#options, 20)
    local started = os.clock()
    tank_auto.scanAttempts = 0
    for offset = 0, budget - 1 do
        local index = (first + offset - 1) % #options + 1
        local model = options[index].model
        if (tank_auto.scanRetry[model] or 0) <= started then
            tank_auto.scanAttempts += 1
            local solution = tank_auto.tank_solve(settings, model)
            if solution then
                tank_auto.scanLastMs = (os.clock() - started) * 1000
                tank_auto.scanCursor = 1
                tank_auto.scanPending = false
                return model, solution
            end
            tank_auto.scanRetry[model] = os.clock() + 0.6
        end
        if os.clock() - started >= 0.008 then
            tank_auto.scanLastMs = (os.clock() - started) * 1000
            tank_auto.scanCursor = index % #options + 1
            tank_auto.scanPending = true
            return nil
        end
    end
    tank_auto.scanLastMs = (os.clock() - started) * 1000
    tank_auto.scanCursor = (first + budget - 1) % #options + 1
    tank_auto.scanPending = #options > budget
end
function tank_auto.tank_find_infantry(settings)
    local options = {}
    for _, player in ipairs(Players:GetPlayers()) do
        local character = player.Character
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        if player ~= LocalPlayer and player.TeamColor ~= LocalPlayer.TeamColor
            and humanoid and humanoid.Health > 0 and humanoid.SeatPart == nil then
            local root = character:FindFirstChild("HumanoidRootPart")
            local distance = root and (root.Position - settings.origin).Magnitude
            if distance and distance >= 20 and distance <= 1800 then
                table.insert(options, {model=character, distance=distance})
            end
        end
    end
    table.sort(options, function(a,b) return a.distance < b.distance end)
    for i = 1, math.min(#options, 12) do
        local solution = tank_auto.tank_solve(settings, options[i].model)
        if solution then return options[i].model, solution end
    end
end
function tank_auto.tank_find_missile()
    local folder = workspace:FindFirstChild("SpawnedVehicles")
    if not folder then return nil end
    local character = LocalPlayer.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    if not root then return nil end
    local options = {}
    for _, model in ipairs(folder:GetChildren()) do
        if model:IsA("Model") and model:GetAttribute("Team") and tank_auto.tank_alive(model) then
            local point = getModelPosition(model)
            local distance = point and (point - root.Position).Magnitude
            if distance and distance > 80 and distance < 6000 then
                table.insert(options, {model=model, distance=distance})
            end
        end
    end
    table.sort(options, function(a, b) return a.distance < b.distance end)
    for i = 1, math.min(#options, 20) do
        local weapon = tank_auto.tank_missile_candidate(options[i].model, nil)
        if weapon then return options[i].model, weapon end
    end
end
function tank_auto.tank_stop()
    tank_auto.tank_release_fire()
    tank_auto.fireWeapon = nil
    if tank_auto.tank_missile_active then missile_mode.autoStop() end
    tank_auto.tank_missile_active, tank_auto.tank_missile_weapon = false, nil
    tank_auto.enabled = false
    tank_auto.tank_button.Text = "Tank auto fire • Off"
    tank_auto.tank_target, tank_auto.tank_solution, tank_auto.tank_ready_since = nil, nil, nil
    tank_auto.tank_target_lost_since = nil
    tank_auto.tank_stalled_since, tank_auto.tank_best_error = nil, math.huge
    select_target(nil)
    if not tank_auto.tank_reload_before then set_reload_enabled(false) end
    tank_auto.tank_status.Text = "Automatic shooting has stopped."
end
tank_auto.stop = tank_auto.tank_stop
tank_auto.set = function(enabled)
    if not enabled then tank_auto.tank_stop() return end
    if missile_mode.enabled then missile_mode.stop() end
    tank_auto.tank_reload_before = reload_enabled
    set_reload_enabled(true)
    tank_auto.enabled = true
    tank_auto.tank_button.Text = "Tank auto fire • On"
    tank_auto.tank_last_scan = 0
    tank_auto.tank_status.Text = "Searching for a target that the missile can reach"
end
table.insert(ballistic_connections, tank_auto.tank_button.Activated:Connect(function()
    tank_auto.set(not tank_auto.enabled)
end))
tank_auto.tank_last_tick = 0
table.insert(ballistic_connections, RunService.Heartbeat:Connect(function()
    if not ballistic_alive then return end
    local tick_now = os.clock()
    if tank_auto.tank_release_at and tick_now >= tank_auto.tank_release_at then tank_auto.tank_release_fire() end
    for i = #tank_auto.tank_pending_flights, 1, -1 do
        local record = tank_auto.tank_pending_flights[i]
        if tick_now >= record.due then
            table.remove(tank_auto.tank_pending_flights, i)
            if record.target.Parent then
                pcall(function()
                    local displacement = record.target:GetPivot().Position - record.pivot
                    local error = record.solution.targetPoint + displacement - record.solution.predicted
                    record.flight.targetDisplacement = displacement
                    record.flight.predictionDelta = error
                    record.flight.predictionError = error.Magnitude
                    record.flight.exploded = record.target:GetAttribute("Exploded") == true
                    record.flight.explosionObserved = record.flight.exploded
                    record.flight.result = "impact unverified"
                end)
            end
        end
    end
    local tick_interval = tank_auto.tank_is_heli(tank_auto.tank_target) and 0.03
        or (tank_auto.tank_target and 0.05 or 0.1)
    if not tank_auto.enabled or tick_now - tank_auto.tank_last_tick < tick_interval then return end
    tank_auto.tank_last_tick = tick_now
    local ok, err = xpcall(function()
        local now = os.clock()
        if tank_auto.tank_missile_active then
            if not tank_auto.tank_alive(tank_auto.tank_target) or not tank_auto.tank_missile_weapon
                or not tank_auto.tank_missile_weapon.Parent then
                missile_mode.autoStop()
                tank_auto.tank_missile_active, tank_auto.tank_missile_weapon = false, nil
                tank_auto.tank_target, tank_auto.tank_solution = nil, nil
                tank_auto.tank_target_lost_since = nil
                return
            end
            local gunner = game:GetService("ReplicatedFirst").NewGuiData.Gunner
            if gunner.Weapons.Data.CurrentlySelected.Value ~= tank_auto.tank_missile_weapon then
                if now - tank_auto.tank_last_switch > 1 then
                    tank_auto.tank_last_switch = now
                    gunner.Weapons.Data.Switch:Fire(tank_auto.tank_missile_weapon)
                end
                tank_auto.tank_status.Text = "Selecting a missile"
                return
            end
            local missile_state, missile_index = ammo_ui.weaponState(tank_auto.tank_missile_weapon)
            local missile_info = missile_state and missile_index
                and missile_state.weapons[missile_index]
            local chamber_key = missile_info and missile_info.chamber
                and shell_modules.ShellNames[missile_info.chamber]
            local chamber_shell = chamber_key and shell_modules[chamber_key]
            if chamber_shell and chamber_shell.Behavior ~= "SACLOS"
                and chamber_shell.Behavior ~= "LGM" and not missile_mode.autoBusy() then
                missile_mode.autoStop()
                tank_auto.tank_missile_active, tank_auto.tank_missile_weapon = false, nil
                tank_auto.tank_target_lost_since = nil
                tank_auto.tank_status.Text = "Game switched to main gun • Resuming main gun aim"
                return
            end
            if not missile_mode.autoBusy() and not tank_auto.tank_missile_candidate(tank_auto.tank_target, nil) then
                tank_auto.tank_target_lost_since = tank_auto.tank_target_lost_since or now
                if now - tank_auto.tank_target_lost_since > 2 then
                    missile_mode.autoStop()
                    tank_auto.tank_missile_active, tank_auto.tank_missile_weapon = false, nil
                    tank_auto.tank_target_lost_since = nil
                    tank_auto.tank_status.Text = "Run out of missiles or the launch path is closed • Return to another weapon."
                    return
                end
            else
                tank_auto.tank_target_lost_since = nil
            end
            local missile_settings = missile_mode.autoStart(tank_auto.tank_target)
            if not missile_settings then
                tank_auto.tank_status.Text = "Waiting to load missiles"
                return
            end
            if missile_mode.autoBusy() then
                tank_auto.tank_status.Text = "Missile guidance •" .. tank_auto.tank_target.Name
                return
            end
            if tank_auto.tank_target_lost_since then
                tank_auto.tank_status.Text = "Waiting for the missile launch path to open •" .. tank_auto.tank_target.Name
                return
            end
            if not missile_mode.autoReady() then
                tank_auto.missileReadySince = nil
                local aim_error = missile_mode.status().aim_error
                tank_auto.tank_status.Text = aim_error and string.format("Aiming missile • Miss %.1f°", aim_error)
                    or "The missile aiming system is being turned on."
                return
            end
            if now - (tank_auto.missileLastAttempt or -math.huge) < 1.5
                or now - (tank_auto.missileLastLaunch or -math.huge) < 1.5 then
                tank_auto.tank_status.Text = "Waiting for confirmation of missile launch"
                return
            end
            if missile_mode.autoReady() then
                tank_auto.missileReadySince = tank_auto.missileReadySince or now
                if now - tank_auto.missileReadySince < 0.18 then
                    tank_auto.tank_status.Text = "Wait for the missile's line of sight to stabilize."
                    return
                end
                local state, index = ammo_ui.weaponState(tank_auto.tank_missile_weapon)
                local info = state and index and state.weapons[index]
                if info and info.chamber and ammo_state.ready(info, workspace:GetServerTimeNow()) then
                    local shoot = gunner.Mobile.Shoot
                    tank_auto.tank_held_shoot = shoot
                    tank_auto.tank_release_at = now + 0.08
                    tank_auto.missileLastAttempt = now
                    tank_auto.missileReadySince = nil
                    tank_auto.tank_last_shot = now
                    tank_auto.tank_shots += 1
                    shoot:Fire("Start")
                    tank_auto.tank_status.Text = "Shoot a missile •" .. tank_auto.tank_target.Name
                end
            end
            return
        end
        local settings, reason = tank_auto.tank_settings()
        if not settings then
            tank_auto.tank_release_fire()
            if not tank_auto.tank_target then
                tank_auto.tank_target, tank_auto.tank_missile_weapon = tank_auto.tank_find_missile()
                if tank_auto.tank_target then
                    tank_auto.tank_missile_active = true
                    tank_auto.tank_status.Text = "Main gun not ready • Missile target found."
                    return
                end
            end
            if tank_auto.tank_target and tank_auto.tank_alive(tank_auto.tank_target) then
                local weapon = tank_auto.tank_missile_candidate(tank_auto.tank_target, nil)
                if weapon then
                    tank_auto.tank_missile_active, tank_auto.tank_missile_weapon = true, weapon
                    tank_auto.tank_status.Text = "Main gun not ready • Change to missile."
                    return
                end
            end
            tank_auto.tank_status.Text = reason
            return
        end
        if not tank_auto.tank_alive(tank_auto.tank_target) then
            tank_auto.tank_release_fire()
            tank_auto.tank_target, tank_auto.tank_solution, tank_auto.tank_ready_since = nil, nil, nil
            tank_auto.tank_target_lost_since = nil
            tank_auto.tank_stalled_since, tank_auto.tank_best_error = nil, math.huge
        end
        local scan_interval = tank_auto.tank_is_heli(tank_auto.tank_target) and 0.025
            or (tank_auto.tank_target and 0.05 or (tank_auto.scanPending and 0.1 or 0.25))
        if now - (tank_auto.tank_last_scan or 0) >= scan_interval then
            tank_auto.tank_last_scan = now
            if (settings.heliFallback or settings.airProxyShell)
                and tank_auto.tank_target and not tank_auto.tank_is_heli(tank_auto.tank_target)
                and now - tank_auto.tank_last_heli_scan >= 0.25 then
                tank_auto.tank_last_heli_scan = now
                local heli_target, heli_solution = tank_auto.tank_find(settings)
                if tank_auto.tank_is_heli(heli_target) then
                    tank_auto.tank_release_fire()
                    tank_auto.tank_target, tank_auto.tank_solution = heli_target, heli_solution
                    tank_auto.tank_target_lost_since = nil
                    tank_auto.tank_ready_since = nil
                end
            end
            if tank_auto.tank_target then
                tank_auto.tank_solution = tank_auto.tank_solve(settings, tank_auto.tank_target)
                if tank_auto.tank_solution then
                    tank_auto.tank_target_lost_since = nil
                else
                    tank_auto.tank_target_lost_since = tank_auto.tank_target_lost_since or now
                    if now - tank_auto.tank_target_lost_since >= 1.5 then
                        tank_auto.tank_blocked[tank_auto.tank_target] = now + 3
                        tank_auto.tank_target = nil
                        tank_auto.tank_target_lost_since = nil
                    end
                end
            end
            if not tank_auto.tank_target then
                tank_auto.tank_target, tank_auto.tank_solution = tank_auto.tank_find(settings)
                if not tank_auto.tank_target and not tank_auto.scanPending then
                    tank_auto.tank_target, tank_auto.tank_solution = tank_auto.tank_find_infantry(settings)
                end
            end
            if tank_auto.tank_target and selected_target ~= tank_auto.tank_target then
                tank_auto.tank_release_fire()
                select_target(tank_auto.tank_target)
                tank_auto.tank_ready_since = nil
                tank_auto.tank_stalled_since, tank_auto.tank_best_error = nil, math.huge
            end
        end
        if not tank_auto.tank_target and settings.shell.Classification == "Machine Gun" then
            tank_auto.tank_target, tank_auto.tank_missile_weapon = tank_auto.tank_find_missile()
            if tank_auto.tank_target then
                tank_auto.tank_release_fire()
                tank_auto.tank_missile_active = true
                tank_auto.tank_status.Text = "Main gun ammunition depleted • Switching to missiles"
                return
            end
        end
        if not tank_auto.tank_target or not tank_auto.tank_solution then
            tank_auto.tank_release_fire()
            tank_auto.tank_ready_since = nil
            tank_auto.tank_status.Text = tank_auto.tank_target and ("Maintain the target • Wait for the missile to fire." .. tank_auto.tank_target.Name)
                or (settings.shell.Classification == "Machine Gun"
                    and "Machine guns waiting for military targets • Missiles still have no way of opening fire."
                    or "The target the missile passed was not found. • Searching.")
            return
        end
        local missile_weapon = tank_auto.tank_missile_candidate(tank_auto.tank_target, settings)
        if missile_weapon then
            tank_auto.tank_release_fire()
            stop_auto_aim()
            tank_auto.tank_missile_active, tank_auto.tank_missile_weapon = true, missile_weapon
            tank_auto.tank_status.Text = "Heavy target armor • Changed to missile."
            return
        end
        aim_active = true
        request_auto_aim(settings, tank_auto.tank_solution)
        local desired = tank_auto.tank_solution.direction * math.cos(tank_auto.tank_solution.angle)
            + Vector3.yAxis * math.sin(tank_auto.tank_solution.angle)
        local current_direction = -settings.muzzle.CFrame.LookVector
        local error_angle = math.deg(math.atan2(current_direction:Cross(desired).Magnitude,
            math.clamp(current_direction:Dot(desired), -1, 1)))
        local distance = (tank_auto.tank_solution.predicted - settings.origin).Magnitude
        local age = math.max(0, os.clock() - tank_auto.tank_solution.solvedAt)
        local margin = tank_auto.tank_solution.radius - tank_auto.tank_solution.residual
            - tank_auto.tank_solution.velocity.Magnitude * age
        if age > 0.2 or margin <= 0 then
            tank_auto.tank_release_fire()
            tank_auto.tank_ready_since = nil
            tank_auto.tank_last_scan = 0
            tank_auto.tank_status.Text = "Target moves quickly • Calculating a new trajectory."
            return
        end
        local tolerance = math.min(0.3, math.deg(math.atan(margin / math.max(distance, 1))))
        if error_angle > tolerance then
            tank_auto.tank_release_fire()
            tank_auto.tank_ready_since = nil
            if error_angle + 0.15 < tank_auto.tank_best_error then
                tank_auto.tank_best_error = error_angle
                tank_auto.tank_stalled_since = now
            end
            tank_auto.tank_stalled_since = tank_auto.tank_stalled_since or now
            if now - tank_auto.tank_stalled_since > 12 then
                tank_auto.tank_blocked[tank_auto.tank_target] = now + 20
                tank_auto.tank_status.Text = "Turret cannot reach this target • Searching for another"
                tank_auto.tank_target, tank_auto.tank_solution, tank_auto.tank_stalled_since = nil, nil, nil
                tank_auto.tank_best_error = math.huge
                tank_auto.tank_last_scan = 0
                stop_auto_aim()
                return
            end
            tank_auto.tank_status.Text = string.format("Aim %s • Miss %.1f°", tank_auto.tank_target.Name, error_angle)
            return
        end
        tank_auto.tank_stalled_since, tank_auto.tank_best_error = nil, math.huge
        tank_auto.tank_ready_since = tank_auto.tank_ready_since or now
        if now - tank_auto.tank_ready_since < 0.06 then return end
        local state, index = ammo_ui.weaponState(settings.weapon)
        local info = state and index and state.weapons[index]
        if tank_auto.tank_is_heli(tank_auto.tank_target) and settings.airProxyShell
            and not tank_auto.isAirProximity(settings.shell) then
            tank_auto.tank_release_fire()
            tank_auto.tank_status.Text = info and info.chamber
                and "Waiting for PROX ammunition • The original ammunition is still in the chamber."
                or "Waiting to load PROX ammunition for the helicopter"
            return
        end
        if not info or not info.chamber or not ammo_state.ready(info, workspace:GetServerTimeNow()) then
            if not info or not info.chamber or (settings.shell.Classification ~= "Autocannon"
                and settings.shell.Classification ~= "Machine Gun"
                and settings.shell.Classification ~= "Rocket") then
                tank_auto.tank_release_fire()
            end
            tank_auto.tank_status.Text = "Waiting to be packed •" .. tank_auto.tank_target.Name
            return
        end
        local shell_name = shell_modules.ShellNames[info.chamber]
        if shell_name and shell_modules[shell_name] ~= settings.shell then tank_auto.tank_release_fire() return end
        local shoot = settings.gunner.Mobile.Shoot
        if tank_auto.tank_held_shoot and tank_auto.tank_held_shoot ~= shoot then tank_auto.tank_release_fire() end
        if not tank_auto.tank_held_shoot then
            tank_auto.tank_last_shot = now
            tank_auto.tank_shots += 1
            tank_auto.tank_held_shoot = shoot
            tank_auto.fireWeapon = settings.weapon
            local fired_target = tank_auto.tank_target
            local fired_solution = tank_auto.tank_solution
            local fired_pivot = fired_target:GetPivot().Position
            tank_auto.tank_last_flight = {target=fired_target.Name, distance=distance,
                flight=fired_solution.time, aimError=error_angle,
                lead=fired_solution.velocity.Magnitude * fired_solution.time,
                result="impact unverified"}
            local flight_record = tank_auto.tank_last_flight
            table.insert(tank_auto.tank_pending_flights, {due=now + fired_solution.time,
                target=fired_target, pivot=fired_pivot, solution=fired_solution, flight=flight_record})
            shoot:Fire("Start")
            if settings.shell.Classification ~= "Autocannon"
                and settings.shell.Classification ~= "Machine Gun"
                and settings.shell.Classification ~= "Rocket" then
                tank_auto.tank_release_at = now + 0.08
            end
        end
        tank_auto.tank_status.Text = settings.infantryAutoFallback
            and Players:GetPlayerFromCharacter(tank_auto.tank_target)
            and "Continuous gun shooting at soldiers • Check the target and wait for loading."
            or "Shot • Target checked and waiting to be loaded."
    end, function(message)
        if debug and debug.traceback then return debug.traceback(tostring(message), 2) end
        return tostring(message)
    end)
    if not ok then
        tank_auto.tank_release_fire()
        warn("[Goirola tank] " .. tostring(err))
        tank_auto.tank_status.Text = "There was an error in the firing command. •" .. tostring(err)
    end
end))
tank_auto.status = function()
    return {revision="long-range-scan-2", enabled=tank_auto.enabled, target=tank_auto.tank_target and tank_auto.tank_target.Name,
        missileActive=tank_auto.tank_missile_active, missileWeapon=tank_auto.tank_missile_weapon and tank_auto.tank_missile_weapon.Name,
        smokeCooldown=smoke_cooldown, smokeVehicle=smoke_vehicle and smoke_vehicle.Name,
        smokeLastDeploy=smoke_last_deploy,
        ammo=tank_auto.tank_ammo_choice, shots=tank_auto.tank_shots, roundsObserved=tank_auto.observedRounds,
        scanMs=tank_auto.scanLastMs, scanAttempts=tank_auto.scanAttempts,
        text=tank_auto.tank_status.Text, lastFlight=tank_auto.tank_last_flight}
end
tank_auto.debug = function(model)
    local settings, reason = tank_auto.tank_settings()
    if not settings then return nil, reason end
    return tank_auto.tank_solve(settings, model)
end

local function cleanup_ballistics()
    if tank_auto.enabled then tank_auto.tank_stop() end
    stop_extras()
    stop_auto_aim()
    ballistic_alive = false
    table.clear(tank_auto.tank_pending_flights)
    for _, connection in ballistic_connections do connection:Disconnect() end
    if getgenv then getgenv()._EnemyMinimapBallistics = nil end
end
if getgenv then
    getgenv()._EnemyMinimapBallistics = {select_target = select_target, solve_arc = solve_arc,
        get_weapon = get_weapon, update = update_ballistics, stop = stop_auto_aim, extras = extras_api,
        missile = missile_mode, tank = tank_auto,
        status = function() return {active = aim_active, text = aim_status.Text} end}
end


local playerDots = {}
local vehicleDots = {}
local conn = nil

local function clearDots()
    for plr, dot in pairs(playerDots) do
        dot:Destroy()
        playerDots[plr] = nil
    end
    for model, dot in pairs(vehicleDots) do
        dot:Destroy()
        vehicleDots[model] = nil
    end
end

local function cleanup()
    if getgenv and getgenv()._GoirolaArmorCleanup then
        pcall(getgenv()._GoirolaArmorCleanup)
        getgenv()._GoirolaUnified = nil
    end
    cleanup_ballistics()
    if conn then
        conn:Disconnect()
        conn = nil
    end
    clearDots()
    if screenGui then
        screenGui:Destroy()
        screenGui = nil
    end
end

conn = RunService.RenderStepped:Connect(function()
    if not screenGui or not screenGui.Parent then
        cleanup()
        return
    end

    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    local mh = pg and pg:FindFirstChild("MinimapHud")
    local area = mh and mh:FindFirstChild("MinimapArea")
    local map = area and area:FindFirstChild("Map")
    local overlays = map and map:FindFirstChild("MapOverlays")
    local topLeft, bottomRight = getMapBounds()

    if not (mh and mh.Enabled and area.Visible and map and map.Visible and overlays and topLeft and bottomRight) then
        clipFrame.Visible = false
        return
    end

    local rootPos = screenGui.AbsolutePosition
    local mapPos = map.AbsolutePosition
    local mapSize = map.AbsoluteSize
    local ovPos = overlays.AbsolutePosition
    local ovSize = overlays.AbsoluteSize

    if mapSize.X <= 1 or mapSize.Y <= 1 then
        clipFrame.Visible = false
        return
    end

    clipFrame.Position = UDim2.fromOffset(mapPos.X - rootPos.X, mapPos.Y - rootPos.Y)
    clipFrame.Size = UDim2.fromOffset(mapSize.X, mapSize.Y)
    overlayFrame.Position = UDim2.fromOffset(ovPos.X - mapPos.X, ovPos.Y - mapPos.Y)
    overlayFrame.Size = UDim2.fromOffset(ovSize.X, ovSize.Y)
    clipFrame.Visible = true

    local inMatch = isCombatTeam(LocalPlayer.Team)
    local myTeamColorStr = tostring(LocalPlayer.TeamColor)
    local svFolder = getSpawnedVehicles()

    local enemyOccupiedVehicles = {}
    local seenPlayers = {}

    if inMatch then
        for _, plr in Players:GetPlayers() do
            if plr ~= LocalPlayer and isCombatTeam(plr.Team) and tostring(plr.TeamColor) ~= myTeamColorStr then
                local char = plr.Character
                local hrp = char and char:FindFirstChild("HumanoidRootPart")
                local hum = char and char:FindFirstChildWhichIsA("Humanoid")
                if hrp and hum and hum.Health > 0 then
                    local seat = hum.SeatPart
                    if seat then
                        local vehModel = findVehicleModel(seat, svFolder)
                        if vehModel then
                            enemyOccupiedVehicles[vehModel] = true
                        else
                            seenPlayers[plr] = true
                            local dot = playerDots[plr]
                            if not dot then
                                dot = makeDot(COLOR_ENEMY_VEHICLE, 9, 2)
                                dot.Name = "P_" .. plr.Name
                                dot.Parent = overlayFrame
                                playerDots[plr] = dot
                                bind_target(dot, plr)
                            end
                            dot.BackgroundColor3 = COLOR_ENEMY_VEHICLE
                            dot.Size = UDim2.fromOffset(9, 9)
                            dot.Position = worldToMapUDim2(hrp.Position, topLeft, bottomRight)
                            dot.Visible = true
                        end
                    else
                        seenPlayers[plr] = true
                        local dot = playerDots[plr]
                        if not dot then
                            dot = makeDot(COLOR_ENEMY_PLAYER, 7, 2)
                            dot.Name = "P_" .. plr.Name
                            dot.Parent = overlayFrame
                            playerDots[plr] = dot
                                bind_target(dot, plr)
                        end
                        dot.BackgroundColor3 = COLOR_ENEMY_PLAYER
                        dot.Size = UDim2.fromOffset(7, 7)
                        dot.Position = worldToMapUDim2(hrp.Position, topLeft, bottomRight)
                        dot.Visible = true
                    end
                end
            end
        end
    end
    for plr, dot in pairs(playerDots) do
        if not seenPlayers[plr] then
            dot:Destroy()
            playerDots[plr] = nil
        end
    end

    local seenVehicles = {}
    if inMatch and svFolder then
        for _, model in svFolder:GetChildren() do
            if model:IsA("Model") and model.Name ~= "DONOT" then
                local vTeam = model:GetAttribute("Team")
                local vTeamStr = vTeam ~= nil and tostring(vTeam) or nil
                local exploded = model:GetAttribute("Exploded")
                local isEnemyVeh = (vTeamStr ~= nil and vTeamStr ~= NEUTRAL_COLOR_STR and vTeamStr ~= myTeamColorStr) or enemyOccupiedVehicles[model]
                if isEnemyVeh and not exploded then
                    local pos = getModelPosition(model)
                    if pos then
                        seenVehicles[model] = true
                        local isHeli = isHeliModel(model)
                        local color = if isHeli then COLOR_ENEMY_HELI else COLOR_ENEMY_VEHICLE
                        local zIdx = if isHeli then 3 else 1
                        local dot = vehicleDots[model]
                        if not dot then
                            dot = makeDot(color, 9, zIdx)
                            dot.Name = "V_" .. model.Name
                            dot.Parent = overlayFrame
                            vehicleDots[model] = dot
                            bind_target(dot, model)
                        else
                            dot.BackgroundColor3 = color
                            dot.ZIndex = zIdx
                        end
                        dot.Position = worldToMapUDim2(pos, topLeft, bottomRight)
                        dot.Visible = true
                    end
                end
            end
        end
    end
    for model, dot in pairs(vehicleDots) do
        if not seenVehicles[model] then
            dot:Destroy()
            vehicleDots[model] = nil
        end
    end
end)

-- The attached ESP GUI and armor presets share one window.
local function mount_armor_page(screenGui, armor_host_panel)
-- Separate placed-armor preset window. Run once after entering the game.
if getgenv and getgenv()._GoirolaArmorCleanup then
    pcall(getgenv()._GoirolaArmorCleanup)
end

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local PathfindingService = game:GetService("PathfindingService")
local RunService = game:GetService("RunService")
local LocalPlayer = Players.LocalPlayer
local owner_name = LocalPlayer.Name
local owner_id = LocalPlayer.UserId
local file_stem = "Goirola_ArmorPresets_" .. owner_name .. "_" .. tostring(owner_id)
local preset_file = file_stem .. ".json"
local backup_file = file_stem .. ".backup.json"
local legacy_file = "Goirola_ArmorPresets.json"
local legacy_backup_file = "Goirola_ArmorPresets.backup.json"
local legacy_claim_file = "Goirola_ArmorPresets.legacy_owner.json"
local placement_event = ReplicatedStorage.Events:WaitForChild("PlacementEvent")
local destroy_event = ReplicatedStorage.Events:WaitForChild("DestroyPlacementEvent")
local placed_folder = workspace:WaitForChild("PlacedBuildings")
local alive = true
local busy = false
local cancel_restore = false
local profiles = {}
local selected_name = nil
local storage_locked = false
local status
local migration_cleanup

local function decode_owned_profiles(raw)
    local payload = HttpService:JSONDecode(raw)
    if type(payload) ~= "table" or payload.ownerName ~= owner_name
        or payload.ownerUserId ~= owner_id or type(payload.profiles) ~= "table" then
        return nil
    end
    for name, profile in pairs(payload.profiles) do
        if type(name) ~= "string" or type(profile) ~= "table"
            or type(profile.entries) ~= "table" then return nil end
    end
    return payload.profiles
end

local function load_profiles(path)
    if not isfile(path) then return nil end
    return decode_owned_profiles(readfile(path))
end

local function current_vehicle()
    local character = LocalPlayer.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    local seat = humanoid and humanoid.SeatPart
    local vehicle = seat and seat.Parent
    while vehicle and vehicle ~= workspace and not vehicle:FindFirstChild("Turrets") do
        vehicle = vehicle.Parent
    end
    if vehicle and vehicle ~= workspace
        and vehicle:GetAttribute("Requester") == LocalPlayer.Name then
        return vehicle
    end
    local root = character and character:FindFirstChild("HumanoidRootPart")
    local folder = workspace:FindFirstChild("SpawnedVehicles")
    if not root or not folder then return nil end
    local nearest, distance = nil, 150
    for _, candidate in ipairs(folder:GetChildren()) do
        if candidate:IsA("Model") and candidate:GetAttribute("Requester") == LocalPlayer.Name then
            local gap = (candidate:GetPivot().Position - root.Position).Magnitude
            if gap < distance then nearest, distance = candidate, gap end
        end
    end
    return nearest
end

local function path_in_vehicle(vehicle, part)
    local path = {}
    local ordinals = {}
    local node = part
    while node and node ~= vehicle do
        table.insert(path, 1, node.Name)
        local ordinal = 0
        for _, sibling in ipairs(node.Parent:GetChildren()) do
            if sibling.Name == node.Name then ordinal += 1 end
            if sibling == node then break end
        end
        table.insert(ordinals, 1, ordinal)
        node = node.Parent
    end
    return node == vehicle and path or nil, node == vehicle and ordinals or nil
end

local function part_at_path(vehicle, path, mount_frame, ordinals)
    if type(path) ~= "table" then return nil, false end
    local candidates = {vehicle}
    for depth, name in ipairs(path) do
        local next_candidates = {}
        for _, parent in ipairs(candidates) do
            local ordinal = 0
            for _, child in ipairs(parent:GetChildren()) do
                if child.Name == name then
                    ordinal += 1
                    if type(ordinals) ~= "table" or #ordinals ~= #path
                        or ordinal == ordinals[depth] then
                        table.insert(next_candidates, child)
                    end
                end
            end
        end
        candidates = next_candidates
        if #candidates == 0 then return nil, false end
    end
    local parts = {}
    for _, candidate in ipairs(candidates) do
        if candidate:IsA("BasePart") then table.insert(parts, candidate) end
    end
    if #parts == 0 then return nil, false end
    if #parts == 1 then return parts[1], false end
    if type(mount_frame) ~= "table" or #mount_frame ~= 12 then return nil, true end
    local expected = vehicle:GetPivot() * CFrame.new(table.unpack(mount_frame))
    local best, best_distance, runner_up = nil, math.huge, math.huge
    for _, part in ipairs(parts) do
        local distance = (part.Position - expected.Position).Magnitude
        if distance < best_distance then
            runner_up = best_distance
            best, best_distance = part, distance
        elseif distance < runner_up then
            runner_up = distance
        end
    end
    if best_distance > 1 or runner_up - best_distance < 0.25 then return nil, true end
    return best, false
end

local function parts_at_path(vehicle, path)
    local candidates = {vehicle}
    for _, name in ipairs(path) do
        local next_candidates = {}
        for _, parent in ipairs(candidates) do
            for _, child in ipairs(parent:GetChildren()) do
                if child.Name == name then table.insert(next_candidates, child) end
            end
        end
        candidates = next_candidates
    end
    local parts = {}
    for _, candidate in ipairs(candidates) do
        if candidate:IsA("BasePart") then table.insert(parts, candidate) end
    end
    return parts
end

local function component_list(frame)
    return {frame:GetComponents()}
end

local function frame_from_list(values)
    if type(values) ~= "table" or #values ~= 12 then return nil end
    return CFrame.new(table.unpack(values))
end

local function capture_placed(vehicle)
    local models, ids = {}, {}
    for _, model in ipairs(placed_folder:GetChildren()) do
        local marker = model:FindFirstChild("WeldedVehicle")
        if marker and marker:IsA("ObjectValue") and marker.Value == vehicle then
            table.insert(models, model)
            ids[model] = tostring(#models)
        end
    end
    local captured = {}
    for _, model in ipairs(models) do
        local weld = model:FindFirstChildWhichIsA("WeldConstraint", true)
        local offset = model:GetAttribute("MountOffset")
        if weld and weld.Part1 and typeof(offset) == "CFrame" then
            local base = weld.Part1
            while base and base ~= vehicle and base.Parent ~= placed_folder do
                base = base.Parent
            end
            if base == vehicle or (base and base.Parent == placed_folder
                and base ~= model and ids[base]) then
                local path, ordinals = path_in_vehicle(base, weld.Part1)
                if path then
                    table.insert(captured, {model = model, parent = base ~= vehicle and base or nil,
                        entry = {id = ids[model], name = model.Name, mount = path,
                            mountOrdinal = ordinals,
                            parentId = base ~= vehicle and ids[base] or nil,
                            mountFrame = component_list(base:GetPivot():ToObjectSpace(weld.Part1.CFrame)),
                            worldFrame = component_list(vehicle:GetPivot():ToObjectSpace(model:GetPivot())),
                            offset = component_list(offset),
                            tool = model:GetAttribute("BuildToolName")}})
                end
            end
        end
    end
    local by_model = {}
    for _, item in ipairs(captured) do by_model[item.model] = item end
    local function depth(item, seen)
        if not item.parent then return 0 end
        if seen[item.model] or not by_model[item.parent] then return 100 end
        seen[item.model] = true
        return 1 + depth(by_model[item.parent], seen)
    end
    table.sort(captured, function(a, b)
        local da, db = depth(a, {}), depth(b, {})
        if da ~= db then return da < db end
        return tonumber(a.entry.id) < tonumber(b.entry.id)
    end)
    return captured, #models
end

local function placed_on(vehicle)
    local captured = capture_placed(vehicle)
    local entries = {}
    for _, item in ipairs(captured) do table.insert(entries, item.entry) end
    return entries
end

local function placed_models_on(vehicle)
    return capture_placed(vehicle)
end

local function by_saved_id(entries)
    local by_id = {}
    for _, entry in ipairs(entries) do
        if entry.id then by_id[tostring(entry.id)] = entry end
    end
    return by_id
end

local function entry_matches(a, b, saved_by_id, current_by_id, depth)
    if a.name ~= b.name or #a.mount ~= #b.mount then return false end
    for i = 1, #a.mount do if a.mount[i] ~= b.mount[i] then return false end end
    local af, bf = frame_from_list(a.offset), frame_from_list(b.offset)
    if not af or not bf or (af.Position - bf.Position).Magnitude > 0.1 then return false end
    if af.LookVector:Dot(bf.LookVector) <= 0.999
        or af.UpVector:Dot(bf.UpVector) <= 0.999 then return false end
    if a.mountOrdinal and b.mountOrdinal then
        if #a.mountOrdinal ~= #b.mountOrdinal then return false end
        for i = 1, #a.mountOrdinal do
            if a.mountOrdinal[i] ~= b.mountOrdinal[i] then return false end
        end
    end
    if (a.parentId ~= nil) ~= (b.parentId ~= nil) then return false end
    if a.parentId then
        if (depth or 0) >= 8 then return false end
        local saved_parent = saved_by_id and saved_by_id[tostring(a.parentId)]
        local current_parent = current_by_id and current_by_id[tostring(b.parentId)]
        if not saved_parent or not current_parent
            or not entry_matches(saved_parent, current_parent,
                saved_by_id, current_by_id, (depth or 0) + 1) then return false end
        local child_a, parent_a = frame_from_list(a.worldFrame),
            frame_from_list(saved_parent.worldFrame)
        local child_b, parent_b = frame_from_list(b.worldFrame),
            frame_from_list(current_parent.worldFrame)
        if not child_a or not parent_a or not child_b or not parent_b then return false end
        local relative_a = parent_a:ToObjectSpace(child_a)
        local relative_b = parent_b:ToObjectSpace(child_b)
        if (relative_a.Position - relative_b.Position).Magnitude > 0.35
            or relative_a.LookVector:Dot(relative_b.LookVector) < 0.995
            or relative_a.UpVector:Dot(relative_b.UpVector) < 0.995 then return false end
    elseif a.mount[1] == "DamageModules" and a.mountFrame and b.mountFrame then
        -- Hull-mounted duplicate part names need their fixed mount position.
        -- Turret mount frames are deliberately excluded because the turret turns.
        local am, bm = frame_from_list(a.mountFrame), frame_from_list(b.mountFrame)
        if am and bm and ((am.Position - bm.Position).Magnitude > 0.35
            or am.LookVector:Dot(bm.LookVector) < 0.995
            or am.UpVector:Dot(bm.UpVector) < 0.995) then return false end
    end
    return true
end

local function world_frame(vehicle, entry)
    local saved_world = frame_from_list(entry.worldFrame)
    if saved_world then return vehicle:GetPivot() * saved_world end
    local mount = part_at_path(vehicle, entry.mount, entry.mountFrame, entry.mountOrdinal)
    local offset = frame_from_list(entry.offset)
    return mount and offset and mount.CFrame * offset or nil
end

local function near_same_place(vehicle, a, b)
    if a.name ~= b.name then return false end
    if a.parentId or b.parentId then return false end
    local af, bf = world_frame(vehicle, a), world_frame(vehicle, b)
    if not af or not bf or (af.Position - bf.Position).Magnitude > 0.35 then return false end
    return af.LookVector:Dot(bf.LookVector) > 0.995
        and af.UpVector:Dot(bf.UpVector) > 0.995
end

local function already_installed(vehicle, entry, profile)
    local current = placed_on(vehicle)
    local saved_by_id = by_saved_id(profile.entries)
    local current_by_id = by_saved_id(current)
    for _, existing in ipairs(current) do
        if entry_matches(entry, existing, saved_by_id, current_by_id)
            or near_same_place(vehicle, entry, existing) then
            return true
        end
    end
    return false
end

local function count_profile_matches(vehicle, entries)
    local current = placed_on(vehicle)
    local saved_by_id, current_by_id = by_saved_id(entries), by_saved_id(current)
    local used = {}
    local matched = 0
    for _, entry in ipairs(entries) do
        for index, installed in ipairs(current) do
            if not used[index] and (entry_matches(entry, installed,
                saved_by_id, current_by_id)
                or near_same_place(vehicle, entry, installed)) then
                used[index] = true
                matched += 1
                break
            end
        end
    end
    return matched
end

local function find_installed_model(vehicle, entry, profile)
    local current = placed_models_on(vehicle)
    local entries = {}
    for _, item in ipairs(current) do table.insert(entries, item.entry) end
    local saved_by_id, current_by_id = by_saved_id(profile.entries), by_saved_id(entries)
    for _, item in ipairs(current) do
        if entry_matches(entry, item.entry, saved_by_id, current_by_id)
            or near_same_place(vehicle, entry, item.entry) then return item.model end
    end
    return nil
end

local function move_into_range(vehicle, target, placement_range)
    local character = LocalPlayer.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    local root = character and character:FindFirstChild("HumanoidRootPart")
    if not humanoid or not root or humanoid.Health <= 0 then return false end
    local safe_range = math.max(placement_range - 1.5, 5)
    humanoid.Sit = false
    if (target - root.Position).Magnitude <= safe_range then return true end
    local outward = Vector3.new(target.X - vehicle:GetPivot().Position.X, 0,
        target.Z - vehicle:GetPivot().Position.Z)
    if outward.Magnitude < 0.1 then
        outward = Vector3.new(target.X - root.Position.X, 0, target.Z - root.Position.Z)
    end
    outward = outward.Magnitude > 0.1 and outward.Unit or Vector3.new(1, 0, 0)
    local guess = target + outward * 6
    local ray_params = RaycastParams.new()
    ray_params.FilterType = Enum.RaycastFilterType.Exclude
    ray_params.FilterDescendantsInstances = {vehicle, placed_folder, character}
    local ground = workspace:Raycast(guess + Vector3.new(0, 40, 0),
        Vector3.new(0, -140, 0), ray_params)
    local goal = ground and ground.Position + Vector3.new(0, humanoid.HipHeight + 2, 0)
        or Vector3.new(guess.X, root.Position.Y, guess.Z)
    status.Text = "Walking to the installation point • Press to stop."
    local waypoints = nil
    local path = PathfindingService:CreatePath({AgentRadius = 2, AgentHeight = 5,
        AgentCanJump = true})
    local path_ok = pcall(function() path:ComputeAsync(root.Position, goal) end)
    if path_ok and path.Status == Enum.PathStatus.Success then
        waypoints = path:GetWaypoints()
    else
        waypoints = {{Position = goal}}
    end
    local deadline = os.clock() + 22
    for _, waypoint in ipairs(waypoints) do
        if cancel_restore or not alive or os.clock() > deadline then break end
        if waypoint.Action == Enum.PathWaypointAction.Jump then humanoid.Jump = true end
        humanoid:MoveTo(waypoint.Position)
        local waypoint_deadline = math.min(deadline, os.clock() + 7)
        while alive and not cancel_restore and os.clock() < waypoint_deadline do
            if (target - root.Position).Magnitude <= safe_range then
                humanoid:MoveTo(root.Position)
                return true
            end
            if (root.Position - waypoint.Position).Magnitude < 2.5 then break end
            task.wait(0.15)
        end
    end
    return (target - root.Position).Magnitude <= safe_range
end

local gui = screenGui
local panel = Instance.new("Frame")
panel.Name = "ArmorPresetsPage"
panel.Size = UDim2.new(1, 0, 1, -46)
panel.Position = UDim2.fromOffset(0, 46)
panel.BackgroundColor3 = Color3.fromRGB(20, 29, 38)
panel.BorderSizePixel = 0
panel.Visible = false
panel.ZIndex = 2
panel.Parent = armor_host_panel
armor_page = panel
local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(0, 8)
corner.Parent = panel
local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -14, 0, 28)
title.Position = UDim2.fromOffset(7, 5)
title.BackgroundTransparency = 1
title.TextColor3 = Color3.new(1, 1, 1)
title.TextSize = 16
title.Text = "Custom Armor Presets"
title.Parent = panel
status = Instance.new("TextLabel")
status.Size = UDim2.new(1, -16, 0, 55)
status.Position = UDim2.fromOffset(8, 390)
status.BackgroundTransparency = 1
status.TextColor3 = Color3.fromRGB(159, 213, 242)
status.TextSize = 13
status.TextWrapped = true
status.Text = "Sit in the vehicle whose armor you want to save or install."
status.Parent = panel
local function button(label, x)
    local b = Instance.new("TextButton")
    b.Size = UDim2.fromOffset(152, 36)
    b.Position = UDim2.fromOffset(x, 44)
    b.BackgroundColor3 = Color3.fromRGB(43, 79, 102)
    b.TextColor3 = Color3.new(1, 1, 1)
    b.TextSize = 14
    b.Text = label
    b.Parent = panel
    local round = Instance.new("UICorner")
    round.CornerRadius = UDim.new(0, 6)
    round.Parent = b
    return b
end
local save_button = button("Save this one.", 8)
local restore_button = button("Install selected items", 170)
local stop_button = Instance.new("TextButton")
stop_button.Size = UDim2.new(1, -16, 0, 30)
stop_button.Position = UDim2.fromOffset(8, 243)
stop_button.BackgroundColor3 = Color3.fromRGB(110, 59, 53)
stop_button.TextColor3 = Color3.new(1, 1, 1)
stop_button.TextSize = 13
stop_button.Text = "Stop running / Stop installing"
stop_button.Parent = panel
local stop_corner = Instance.new("UICorner")
stop_corner.CornerRadius = UDim.new(0, 6)
stop_corner.Parent = stop_button
local reinstall_button = Instance.new("TextButton")
reinstall_button.Size = UDim2.new(1, -16, 0, 30)
reinstall_button.Position = UDim2.fromOffset(8, 279)
reinstall_button.BackgroundColor3 = Color3.fromRGB(55, 99, 71)
reinstall_button.TextColor3 = Color3.new(1, 1, 1)
reinstall_button.TextSize = 13
reinstall_button.Text = "Repair positions / Reinstall"
reinstall_button.Parent = panel
local reinstall_corner = Instance.new("UICorner")
reinstall_corner.CornerRadius = UDim.new(0, 6)
reinstall_corner.Parent = reinstall_button
local import_button = Instance.new("TextButton")
import_button.Size = UDim2.new(1, -16, 0, 30)
import_button.Position = UDim2.fromOffset(8, 315)
import_button.BackgroundColor3 = Color3.fromRGB(89, 75, 119)
import_button.TextColor3 = Color3.new(1, 1, 1)
import_button.TextSize = 13
import_button.Text = "Import old shared save to this account"
import_button.Visible = false
import_button.Parent = panel
local import_corner = Instance.new("UICorner")
import_corner.CornerRadius = UDim.new(0, 6)
import_corner.Parent = import_button
local migrate_button = Instance.new("TextButton")
migrate_button.Size = UDim2.new(1, -16, 0, 30)
migrate_button.Position = UDim2.fromOffset(8, 351)
migrate_button.BackgroundColor3 = Color3.fromRGB(89, 75, 119)
migrate_button.TextColor3 = Color3.new(1, 1, 1)
migrate_button.TextSize = 13
migrate_button.Text = "Recover old preset: Select mounting points on the vehicle"
migrate_button.Visible = false
migrate_button.Parent = panel
local migrate_corner = Instance.new("UICorner")
migrate_corner.CornerRadius = UDim.new(0, 6)
migrate_corner.Parent = migrate_button
local list = Instance.new("ScrollingFrame")
list.Name = "SavedVehicles"
list.Size = UDim2.new(1, -16, 0, 146)
list.Position = UDim2.fromOffset(8, 88)
list.BackgroundColor3 = Color3.fromRGB(15, 22, 30)
list.BorderSizePixel = 0
list.ScrollBarThickness = 5
list.CanvasSize = UDim2.fromOffset(0, 0)
list.Parent = panel
local list_layout = Instance.new("UIListLayout")
list_layout.SortOrder = Enum.SortOrder.LayoutOrder
list_layout.Padding = UDim.new(0, 4)
list_layout.Parent = list

local function render_list()
    for _, child in ipairs(list:GetChildren()) do
        if child:IsA("TextButton") then child:Destroy() end
    end
    local names = {}
    for name in pairs(profiles) do table.insert(names, name) end
    local vehicle = current_vehicle()
    local current_name = vehicle and vehicle.Name
    table.sort(names, function(a, b)
        if a == current_name then return true end
        if b == current_name then return false end
        return a < b
    end)
    if not selected_name or not profiles[selected_name] then selected_name = names[1] end
    save_button.Text = current_name and profiles[current_name]
        and "Overwrite this vehicle's preset" or "Save this vehicle's preset"
    for order, name in ipairs(names) do
        local item = Instance.new("TextButton")
        item.Name = name
        item.LayoutOrder = order
        item.Size = UDim2.new(1, -8, 0, 32)
        item.BackgroundColor3 = name == selected_name
            and Color3.fromRGB(53, 111, 82) or Color3.fromRGB(35, 49, 62)
        item.TextColor3 = Color3.new(1, 1, 1)
        item.TextSize = 13
        item.TextXAlignment = Enum.TextXAlignment.Left
        item.Text = string.format("%s • %d pieces", name, #profiles[name].entries)
        item.Parent = list
        item.Activated:Connect(function()
            if busy then return end
            selected_name = name
            render_list()
            status.Text = "Selected " .. name .. " • " .. #profiles[name].entries .. " items"
        end)
    end
    list.CanvasSize = UDim2.fromOffset(0, #names * 36)
end

local function persist_profiles(changed_name)
    local previous = isfile(preset_file) and readfile(preset_file) or nil
    if previous then
        local decoded_ok, decoded_previous = pcall(decode_owned_profiles, previous)
        if not decoded_ok or not decoded_previous then
            error("The existing save is unreadable or belongs to another user. No data was overwritten.")
        end
        if decoded_previous then
            -- Another script instance may have saved a different vehicle since this
            -- instance loaded. Keep the latest disk copy of every other profile.
            for name, disk_profile in pairs(decoded_previous) do
                if name ~= changed_name and type(disk_profile) == "table"
                    and type(disk_profile.entries) == "table" then
                    profiles[name] = disk_profile
                end
            end
            local history_file = file_stem .. ".history-"
                .. tostring(os.time()) .. "-"
                .. string.sub(HttpService:GenerateGUID(false), 1, 8) .. ".json"
            writefile(history_file, previous)
            writefile(backup_file, previous)
        end
    end
    local encoded = HttpService:JSONEncode({
        ownerName = owner_name, ownerUserId = owner_id, profiles = profiles,
    })
    writefile(preset_file, encoded)
    local written = readfile(preset_file)
    if written ~= encoded then error("The log file is not fully written.") end
    local decoded = decode_owned_profiles(written)
    if not decoded then error("The log file cannot be read back for this user.") end
    for name, profile in pairs(profiles) do
        if not decoded[name] or #decoded[name].entries ~= #profile.entries then
            error("The information read back is incomplete:" .. name)
        end
    end
end

local function save_profile(replace_smaller)
    if busy then
        status.Text = "Stop the work in progress before recording a new batch."
        return
    end
    if storage_locked then
        status.Text = "The original file is unreadable. • Save the file first to prevent data loss."
        return
    end
    local vehicle = current_vehicle()
    if not vehicle then status.Text = "Sit in the car you want to record first." return end
    local captured, total = capture_placed(vehicle)
    local entries = {}
    for _, item in ipairs(captured) do table.insert(entries, item.entry) end
    if #entries ~= total then
        status.Text = string.format("Found a %d piece, but captured the anchor point. %d • Wait for the parts to load completely.",
            total, #entries)
        return
    end
    if #entries == 0 then status.Text = "No armor pieces attached to " .. vehicle.Name return end
    local previous = profiles[vehicle.Name]
    if previous and #entries < #previous.entries and replace_smaller ~= true then
        status.Text = string.format("This one has %d pieces, but the original set has %d • not yet overwritten.",
            #entries, #previous.entries)
        return
    end
    profiles[vehicle.Name] = {vehicle = vehicle.Name, entries = entries,
        savedAt = os.time()}
    local ok, err = pcall(persist_profiles, vehicle.Name)
    if not ok then
        profiles[vehicle.Name] = previous
        status.Text = "Failed to save file •" .. tostring(err)
        return
    end
    selected_name = vehicle.Name
    render_list()
    status.Text = ok and ((previous and "Overwrite" or "record")
        .. vehicle.Name .. " • " .. #entries .. "item •"
        .. os.date("%d/%m %H:%M", profiles[vehicle.Name].savedAt))
        or ("Failed to save file •" .. tostring(err))
end

local function restore_profile(attempt)
    attempt = type(attempt) == "number" and attempt or 1
    if busy then return end
    local vehicle = current_vehicle()
    if not vehicle then status.Text = "Sit in the car model that will be installed first." return end
    local profile = selected_name and profiles[selected_name]
    if not profile then status.Text = "Select a vehicle from the previously saved list." return end
    if vehicle.Name ~= selected_name then
        status.Text = "This set is for" .. selected_name .. "• Now in" .. vehicle.Name
        return
    end
    for _, entry in ipairs(profile.entries) do
        if not entry.worldFrame then
            status.Text = "The old set does not have the actual coordinates of the pieces. • Recorded from the complete set first."
            return
        end
    end
    busy = true
    cancel_restore = false
    task.spawn(function()
        local job_ok, job_error = xpcall(function()
        local sent, skipped, missing, confirmed, out_of_range, ambiguous = 0, 0, 0, 0, 0, 0
        local rejected_in_row = 0
        local handled = {}
        local by_id = {}
        for _, saved_entry in ipairs(profile.entries) do
            if saved_entry.id then by_id[tostring(saved_entry.id)] = saved_entry end
        end
        for index, entry in ipairs(profile.entries) do
            if not alive or cancel_restore or not vehicle.Parent
                or vehicle:GetAttribute("Requester") ~= LocalPlayer.Name then break end
            local duplicate = false
            for _, previous in ipairs(handled) do
                if near_same_place(vehicle, entry, previous) then duplicate = true break end
            end
            if duplicate or already_installed(vehicle, entry, profile) then
                skipped += 1
            else
                table.insert(handled, entry)
                local base = vehicle
                if entry.parentId then
                    local parent_entry = by_id[tostring(entry.parentId)]
                    base = parent_entry and find_installed_model(vehicle,
                        parent_entry, profile) or nil
                end
                if not base then
                    missing += 1
                    status.Text = "The parent piece is not installed yet. • Will try the child piece again."
                    continue
                end
                local mount, unclear = part_at_path(base, entry.mount,
                    entry.mountFrame, entry.mountOrdinal)
                if unclear then
                    ambiguous += 1
                    continue
                end
                local offset = frame_from_list(entry.offset)
                local desired = mount and offset and mount.CFrame * offset or nil
                local character = LocalPlayer.Character
                local root = character and character:FindFirstChild("HumanoidRootPart")
                local template = ReplicatedStorage.PlaceableModels:FindFirstChild(entry.name)
                local placement_range = 15 * (template and
                    (template:GetAttribute("MaxDistanceMultiplier") or 1) or 1)
                if mount and offset and root then
                    local target = desired.Position
                    local distance = (target - root.Position).Magnitude
                    if distance > placement_range then
                        if not move_into_range(vehicle, target, placement_range) then
                            out_of_range += 1
                            continue
                        end
                    end
                end
                if cancel_restore then break end
                local humanoid = character and character:FindFirstChildOfClass("Humanoid")
                local tool = character and character:FindFirstChild(entry.tool or "")
                if not tool then tool = LocalPlayer.Backpack:FindFirstChild(entry.tool or "") end
                if tool and humanoid and tool.Parent ~= character then
                    humanoid:EquipTool(tool)
                    local deadline = os.clock() + 2
                    repeat
                        task.wait(0.1)
                    until tool.Parent == character or os.clock() >= deadline
                    if tool.Parent == character then task.wait(0.6) end
                end
                if mount and offset and tool then
                    if tool.Parent == character then
                        local ok = pcall(function()
                            local build_tool = tool:FindFirstChild("MatCost") and tool or nil
                            placement_event:FireServer(entry.name, desired,
                                mount, offset, build_tool, {})
                        end)
                        if ok then
                            sent += 1
                            local installed_now = false
                            local confirm_deadline = os.clock() + 3
                            repeat
                                task.wait(0.12)
                                local current = placed_on(vehicle)
                                local current_by_id = by_saved_id(current)
                                for _, installed in ipairs(current) do
                                    if entry_matches(entry, installed,
                                        by_id, current_by_id)
                                        or near_same_place(vehicle, entry, installed) then
                                        confirmed += 1
                                        installed_now = true
                                        break
                                    end
                                end
                            until installed_now or cancel_restore or not alive
                                or not vehicle.Parent or os.clock() >= confirm_deadline
                            rejected_in_row = installed_now and 0 or rejected_in_row + 1
                        else
                            missing += 1
                        end
                    else
                        missing += 1
                        status.Text = "holding tools" .. tostring(entry.tool) .. "unsuccessful"
                    end
                else
                    missing += 1
                end
            end
            if cancel_restore then break end
            status.Text = string.format("%s • Check %d / %d pieces • Install %d",
                vehicle.Name, index, #profile.entries, confirmed)
            if rejected_in_row >= 3 then
                status.Text = "The game does not accept 3 pieces in a row • Check position/points."
                break
            end
            task.wait(0.25)
        end
        task.wait(0.5)
        local present = #placed_on(vehicle)
        local matched = count_profile_matches(vehicle, profile.entries)
        if alive and not cancel_restore and matched < #profile.entries
            and attempt < 3 and (confirmed > 0 or attempt == 1) then
            status.Text = string.format("at position %d/%d • Trying the broken piece again.",
                matched, #profile.entries)
            busy = false
            task.wait(0.7)
            if alive and not cancel_restore then restore_profile(attempt + 1) end
            return
        end
        if cancel_restore then
            status.Text = string.format("Stopped • Install %d • Found %d item.", confirmed, present)
        elseif rejected_in_row < 3 then
            status.Text = string.format("%s • at position %d/%d • found %d Piece%s",
                vehicle.Name, matched, #profile.entries, present,
                matched == #profile.entries and "• complete" or "• Still lacking")
        else
            status.Text = string.format("%s • Position %d/%d • The game rejects many pieces.",
                vehicle.Name, matched, #profile.entries)
        end
        busy = false
        end, tostring)
        if not job_ok then
            busy = false
            status.Text = "Installation stopped because of an error •" .. tostring(job_error)
            warn("[Goirola armor restore] " .. tostring(job_error))
        end
    end)
end

local function reinstall_profile()
    if busy then return end
    local vehicle = current_vehicle()
    if not vehicle then status.Text = "Stay near your own car first." return end
    local profile = selected_name and profiles[selected_name]
    if not profile or vehicle.Name ~= selected_name then
        status.Text = "Select the item that matches this car first."
        return
    end
    for _, entry in ipairs(profile.entries) do
        if not entry.mountFrame or not entry.worldFrame then
            status.Text = "The old set doesn't have the actual coordinates. • The armor hasn't been taken off yet."
            return
        end
        if not frame_from_list(entry.offset) then
            status.Text = "There is a mounting point that cannot be found. • Not yet disassembled."
            return
        end
        if not entry.parentId then
            local mount, unclear = part_at_path(vehicle, entry.mount,
                entry.mountFrame, entry.mountOrdinal)
            if not mount or unclear then
                status.Text = "There is a mounting point that cannot be found. • Not yet disassembled."
                return
            end
        end
    end
    local wanted = {}
    for _, entry in ipairs(profile.entries) do wanted[entry.name] = true end
    local matched = {}
    local remove = {}
    local installed = placed_models_on(vehicle)
    local installed_entries = {}
    for _, item in ipairs(installed) do table.insert(installed_entries, item.entry) end
    local saved_by_id = by_saved_id(profile.entries)
    local current_by_id = by_saved_id(installed_entries)
    for _, item in ipairs(installed) do
        if wanted[item.entry.name] then
            local found
            for index, desired in ipairs(profile.entries) do
                if not matched[index] and (entry_matches(desired, item.entry,
                    saved_by_id, current_by_id)
                    or near_same_place(vehicle, desired, item.entry)) then
                    found = index
                    break
                end
            end
            if found then
                matched[found] = true
            else
                table.insert(remove, item.model)
            end
        end
    end
    busy = true
    cancel_restore = false
    task.spawn(function()
        local job_ok, job_error = xpcall(function()
        local removed = 0
        for index, model in ipairs(remove) do
            if not alive or cancel_restore or not model.Parent or not vehicle.Parent then break end
            local tool_name = model:GetAttribute("BuildToolName")
            local character = LocalPlayer.Character
            local humanoid = character and character:FindFirstChildOfClass("Humanoid")
            local root = character and character:FindFirstChild("HumanoidRootPart")
            local tool = character and character:FindFirstChild(tool_name or "")
            if not tool then tool = LocalPlayer.Backpack:FindFirstChild(tool_name or "") end
            if not humanoid or not root or not tool then
                status.Text = "Cannot find disassembly tool • Stopped."
                break
            end
            local range = 15 * (model:GetAttribute("MaxDistanceMultiplier") or 1)
            if not move_into_range(vehicle, model:GetPivot().Position, range) then
                status.Text = "Walked to a piece that could not be removed • Stopped."
                break
            end
            if cancel_restore then break end
            if tool.Parent ~= character then
                humanoid:EquipTool(tool)
                local equip_deadline = os.clock() + 2
                repeat task.wait(0.1)
                until tool.Parent == character or os.clock() >= equip_deadline
                if tool.Parent == character then task.wait(0.6) end
            end
            if tool.Parent ~= character then
                status.Text = "Cannot hold removal tool • Stopped."
                break
            end
            status.Text = string.format("The piece is being removed in the wrong position. %d / %d", index, #remove)
            local sent_ok = pcall(function() destroy_event:FireServer(model, tool) end)
            if not sent_ok then
                status.Text = "Unsuccessful sending of disconnect command • Stopped."
                break
            end
            local remove_deadline = os.clock() + 2
            while model.Parent and os.clock() < remove_deadline and not cancel_restore do
                task.wait(0.1)
            end
            if model.Parent then
                status.Text = "The game won't remove this piece. • Stop to avoid stacking."
                break
            end
            removed += 1
            task.wait(0.2)
        end
        local completed_removal = removed == #remove
        busy = false
        if cancel_restore then
            status.Text = string.format("Stopped • Remove %d piece.", removed)
        elseif completed_removal then
            status.Text = string.format("Removed wrong piece %d piece • Reinstalling.", removed)
            restore_profile()
        end
        end, tostring)
        if not job_ok then
            busy = false
            status.Text = "Repair stop position due to error •" .. tostring(job_error)
            warn("[Goirola armor reinstall] " .. tostring(job_error))
        end
    end)
end

local function migrate_legacy_profile()
    if busy then return end
    if storage_locked then status.Text = "The log file is unreadable. • The data has not been edited." return end
    local vehicle = current_vehicle()
    local profile = selected_name and profiles[selected_name]
    if not vehicle or not profile or vehicle.Name ~= selected_name then
        status.Text = "Be near the selected car model before restoring the old set."
        return
    end
    local copies, pending = {}, {}
    for index, entry in ipairs(profile.entries) do
        local copy = table.clone(entry)
        copies[index] = copy
        if not copy.mountFrame then
            local choices = parts_at_path(vehicle, copy.mount)
            if #choices == 0 then
                status.Text = "Anchor points in the old set are missing. • The file has not been edited."
                return
            elseif #choices == 1 then
                copy.mountFrame = component_list(vehicle:GetPivot():ToObjectSpace(choices[1].CFrame))
            else
                table.insert(pending, {index = index, choices = choices})
            end
        end
    end
    local function save_migrated()
        local old_entries = profile.entries
        profile.entries = copies
        local ok, err = pcall(persist_profiles, vehicle.Name)
        if not ok then
            profile.entries = old_entries
            status.Text = "Save the location where the recovery failed •" .. tostring(err)
        else
            status.Text = "All mounting points have been recovered. • Press Repair position / Reinstall."
        end
    end
    if #pending == 0 then save_migrated() return end
    busy = true
    cancel_restore = false
    local mouse = LocalPlayer:GetMouse()
    local preview = Instance.new("Part")
    preview.Name = "GoirolaMountPreview"
    preview.Anchored = true
    preview.CanCollide = false
    preview.CanTouch = false
    preview.CanQuery = false
    preview.Material = Enum.Material.Neon
    preview.Color = Color3.fromRGB(85, 225, 235)
    preview.Transparency = 0.55
    preview.Size = Vector3.new(2, 1, 2)
    preview.Parent = workspace
    local move_connection, click_connection
    local cursor, hovered = 1, nil
    local function cleanup(message)
        if move_connection then move_connection:Disconnect() end
        if click_connection then click_connection:Disconnect() end
        preview:Destroy()
        migration_cleanup = nil
        busy = false
        if message then status.Text = message end
    end
    migration_cleanup = cleanup
    local function show_step()
        local item = pending[cursor]
        if not item then
            cleanup()
            save_migrated()
            return
        end
        hovered = nil
        preview.Transparency = 1
        status.Text = string.format("Recover anchor %d/%d • %s: Aim the pad on the car and click.",
            cursor, #pending, copies[item.index].name)
    end
    local function under_panel()
        local position, size = panel.AbsolutePosition, panel.AbsoluteSize
        return mouse.X >= position.X and mouse.X <= position.X + size.X
            and mouse.Y >= position.Y and mouse.Y <= position.Y + size.Y
    end
    local function update_hover()
        if cancel_restore or not alive or not vehicle.Parent
            or current_vehicle() ~= vehicle then
            cleanup("Stopped restoring the old set. • The original files still exist.")
            return
        end
        if under_panel() then
            hovered = nil
            preview.Transparency = 1
            return
        end
        local ray = mouse.UnitRay
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        params.FilterDescendantsInstances = {LocalPlayer.Character, placed_folder, preview}
        local hit = workspace:Raycast(ray.Origin, ray.Direction * 1000, params)
        local choice, distance = nil, 3
        if hit then
            for _, part in ipairs(pending[cursor].choices) do
                local gap = (part.Position - hit.Position).Magnitude
                if part == hit.Instance then gap = 0 end
                if gap < distance then choice, distance = part, gap end
            end
        end
        hovered = choice
        if choice then
            local entry = copies[pending[cursor].index]
            local offset = frame_from_list(entry.offset)
            local template = ReplicatedStorage.PlaceableModels:FindFirstChild(entry.name)
            preview.Size = template and template:IsA("Model")
                and template:GetExtentsSize() or Vector3.new(2, 1, 2)
            preview.CFrame = choice.CFrame * offset
            preview.Transparency = 0.55
        else
            preview.Transparency = 1
        end
    end
    move_connection = mouse.Move:Connect(update_hover)
    click_connection = mouse.Button1Down:Connect(function()
        if under_panel() or not hovered or cancel_restore then return end
        local item = pending[cursor]
        copies[item.index].mountFrame = component_list(
            vehicle:GetPivot():ToObjectSpace(hovered.CFrame))
        cursor += 1
        show_step()
    end)
    show_step()
end

save_button.Activated:Connect(function() save_profile(true) end)
restore_button.Activated:Connect(function() restore_profile() end)
reinstall_button.Activated:Connect(reinstall_profile)
migrate_button.Activated:Connect(migrate_legacy_profile)
stop_button.Activated:Connect(function()
    cancel_restore = true
    if migration_cleanup then
        migration_cleanup("Stopped restoring the old set. • The original files still exist.")
        return
    end
    local character = LocalPlayer.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    if root and humanoid then humanoid:MoveTo(root.Position) end
    status.Text = "Stopping installation"
end)
local function load_legacy_profiles(path)
    if not isfile(path) then return nil end
    local decoded = HttpService:JSONDecode(readfile(path))
    if type(decoded) ~= "table" then return nil end
    for name, profile in pairs(decoded) do
        if type(name) ~= "string" or type(profile) ~= "table"
            or type(profile.entries) ~= "table" then return nil end
    end
    return decoded
end

local function claim_legacy_save()
    local claim = {ownerName = owner_name, ownerUserId = owner_id}
    if isfile(legacy_claim_file) then
        local saved_claim = HttpService:JSONDecode(readfile(legacy_claim_file))
        return type(saved_claim) == "table" and saved_claim.ownerName == owner_name
            and saved_claim.ownerUserId == owner_id
    end
    writefile(legacy_claim_file, HttpService:JSONEncode(claim))
    local saved_claim = HttpService:JSONDecode(readfile(legacy_claim_file))
    return type(saved_claim) == "table" and saved_claim.ownerName == owner_name
        and saved_claim.ownerUserId == owner_id
end

local function legacy_import_available()
    if isfile(preset_file) or isfile(backup_file)
        or not (isfile(legacy_file) or isfile(legacy_backup_file)) then return false end
    if not isfile(legacy_claim_file) then return true end
    local ok, claim = pcall(function()
        return HttpService:JSONDecode(readfile(legacy_claim_file))
    end)
    return ok and type(claim) == "table" and claim.ownerName == owner_name
        and claim.ownerUserId == owner_id
end

local function import_legacy_save()
    if busy or not legacy_import_available() then
        status.Text = "No old save is available for this account."
        return
    end
    local primary_ok, primary = pcall(load_legacy_profiles, legacy_file)
    local legacy = primary_ok and primary or nil
    if not legacy then
        local backup_ok, backup = pcall(load_legacy_profiles, legacy_backup_file)
        legacy = backup_ok and backup or nil
    end
    if not legacy then
        status.Text = "The old save is unreadable. No data was changed."
        return
    end
    local claimed_ok, claimed = pcall(claim_legacy_save)
    if not claimed_ok or not claimed then
        status.Text = "The old save was claimed by another account."
        return
    end
    local previous = profiles
    profiles = legacy
    local saved_ok, err = pcall(persist_profiles, nil)
    if not saved_ok then
        profiles = previous
        status.Text = "Could not import the old save: " .. tostring(err)
        return
    end
    import_button.Visible = false
    local vehicle = current_vehicle()
    selected_name = vehicle and profiles[vehicle.Name] and vehicle.Name or nil
    render_list()
    status.Text = "Imported old armor presets for " .. owner_name
end
import_button.Activated:Connect(import_legacy_save)
import_button.Visible = legacy_import_available()
local ok, saved = pcall(load_profiles, preset_file)
if not ok or not saved then
    local backup_ok, backup = pcall(load_profiles, backup_file)
    if backup_ok and backup then
        profiles = backup
        status.Text = "Items were restored from the backup file."
    elseif isfile(preset_file) then
        storage_locked = true
        status.Text = "The log file is unreadable • The original data has not been overwritten."
    end
else
    profiles = saved
end
local current = current_vehicle()
if current and profiles[current.Name] then selected_name = current.Name end
render_list()
local last_vehicle = current
local last_vehicle_check = 0
local vehicle_watch_connection = RunService.Heartbeat:Connect(function()
    if not alive or busy or os.clock() - last_vehicle_check < 0.6 then return end
    last_vehicle_check = os.clock()
    local vehicle = current_vehicle()
    if vehicle ~= last_vehicle then
        last_vehicle = vehicle
        if vehicle and profiles[vehicle.Name] then
            selected_name = vehicle.Name
        end
        render_list()
        list.CanvasPosition = Vector2.zero
        if vehicle and profiles[vehicle.Name] then
            status.Text = string.format("Found original save %s • %d piece • This car has %d • Completely rearrange and press save over.",
                vehicle.Name, #profiles[vehicle.Name].entries,
                #placed_on(vehicle))
        end
    end
end)

if getgenv then
    getgenv()._GoirolaArmorPresets = {save = save_profile, restore = restore_profile,
        reinstall = reinstall_profile,
        migrate = migrate_legacy_profile,
        stop = function()
            cancel_restore = true
            if migration_cleanup then
                migration_cleanup("Stopped restoring the old set. • The original files still exist.")
                return
            end
            local character = LocalPlayer.Character
            local root = character and character:FindFirstChild("HumanoidRootPart")
            local humanoid = character and character:FindFirstChildOfClass("Humanoid")
            if root and humanoid then humanoid:MoveTo(root.Position) end
        end,
        status = function()
            local vehicle = current_vehicle()
            local names = {}
            for name in pairs(profiles) do table.insert(names, name) end
            table.sort(names)
            return {vehicle = vehicle and vehicle.Name, selected = selected_name,
                saved = selected_name and profiles[selected_name]
                    and #profiles[selected_name].entries or 0,
                savedAt = selected_name and profiles[selected_name]
                    and profiles[selected_name].savedAt,
                vehicles = names, current = vehicle and #placed_on(vehicle) or 0,
                text = status.Text, busy = busy}
        end}
    getgenv()._GoirolaArmorCleanup = function()
        alive = false
        cancel_restore = true
        vehicle_watch_connection:Disconnect()
        if migration_cleanup then migration_cleanup() end
        panel:Destroy()
        getgenv()._GoirolaArmorPresets = nil
    end
end

end
mount_armor_page(screenGui, panel)

local function mount_page_tabs()
settings_page = Instance.new("Frame")
settings_page.Name = "SettingsPage"
settings_page.Size = UDim2.new(1, 0, 1, -46)
settings_page.Position = UDim2.fromOffset(0, 46)
settings_page.BackgroundColor3 = Color3.fromRGB(20, 29, 38)
settings_page.BorderSizePixel = 0
settings_page.Visible = false
settings_page.Parent = panel

local settings_title = Instance.new("TextLabel")
settings_title.Size = UDim2.new(1, -24, 0, 30)
settings_title.Position = UDim2.fromOffset(12, 14)
settings_title.BackgroundTransparency = 1
settings_title.Font = Enum.Font.GothamBold
settings_title.TextSize = 17
settings_title.TextColor3 = Color3.fromRGB(234, 244, 250)
settings_title.TextXAlignment = Enum.TextXAlignment.Left
settings_title.Text = "Hotkeys"
settings_title.Parent = settings_page

local settings_hint = Instance.new("TextLabel")
settings_hint.Size = UDim2.new(1, -24, 0, 28)
settings_hint.Position = UDim2.fromOffset(12, 43)
settings_hint.BackgroundTransparency = 1
settings_hint.TextSize = 12
settings_hint.TextColor3 = Color3.fromRGB(159, 190, 207)
settings_hint.TextXAlignment = Enum.TextXAlignment.Left
settings_hint.Text = "Click the right button and press the new key • Esc to cancel."
settings_hint.Parent = settings_page

local setting_status = Instance.new("TextLabel")
setting_status.Size = UDim2.new(1, -24, 0, 38)
setting_status.Position = UDim2.fromOffset(12, 360)
setting_status.BackgroundTransparency = 1
setting_status.TextSize = 12
setting_status.TextWrapped = true
setting_status.TextColor3 = Color3.fromRGB(159, 213, 242)
setting_status.Text = "F4 can hide or show the UI even if the window is hidden."
setting_status.Parent = settings_page

local bind_definitions = {
    {"toggleUI", "Hide/Show UI"},
    {"cancel", "Stop aiming/cancel"},
    {"reload", "Auto reload"},
    {"camera", "Projectile camera"},
    {"missile", "Missile guidance"},
    {"tank", "Tank auto fire"},
    {"armorInstall", "Install armor"},
}
local bind_buttons = {}
local function refresh_bind_buttons()
    for action, button in pairs(bind_buttons) do
        button.Text = capture_action == action and "Press the button..."
            or (keybinds[action] == "None" and "Set the button" or keybinds[action])
    end
end
local function persist_keybinds()
    local ok, err = pcall(function()
        local encoded = settings_json:JSONEncode({
            ownerName = LocalPlayer.Name,
            ownerUserId = LocalPlayer.UserId,
            keybinds = keybinds,
        })
        writefile(settings_file, encoded)
        assert(readfile(settings_file) == encoded, "The button value is read back incorrectly.")
    end)
    setting_status.Text = ok and "Hotkeys saved"
        or ("Hotkey works for this session, but saving failed: " .. tostring(err))
end
for index, definition in ipairs(bind_definitions) do
    local action, label_text = definition[1], definition[2]
    local row = Instance.new("Frame")
    row.Name = action .. "KeyRow"
    row.Size = UDim2.new(1, -24, 0, 38)
    row.Position = UDim2.fromOffset(12, 75 + (index - 1) * 42)
    row.BackgroundColor3 = Color3.fromRGB(31, 45, 58)
    row.BorderSizePixel = 0
    row.Parent = settings_page
    local row_corner = Instance.new("UICorner")
    row_corner.CornerRadius = UDim.new(0, 6)
    row_corner.Parent = row
    local label = Instance.new("TextLabel")
    label.Size = UDim2.new(1, -115, 1, 0)
    label.Position = UDim2.fromOffset(10, 0)
    label.BackgroundTransparency = 1
    label.TextColor3 = Color3.fromRGB(228, 239, 247)
    label.TextSize = 13
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.Text = label_text
    label.Parent = row
    local bind_button = Instance.new("TextButton")
    bind_button.Name = action .. "KeyButton"
    bind_button.Size = UDim2.fromOffset(100, 30)
    bind_button.Position = UDim2.new(1, -106, 0, 4)
    bind_button.BackgroundColor3 = Color3.fromRGB(48, 87, 110)
    bind_button.TextColor3 = Color3.new(1, 1, 1)
    bind_button.TextSize = 13
    bind_button.Parent = row
    local bind_corner = Instance.new("UICorner")
    bind_corner.CornerRadius = UDim.new(0, 6)
    bind_corner.Parent = bind_button
    bind_buttons[action] = bind_button
    table.insert(ballistic_connections, bind_button.Activated:Connect(function()
        capture_action = action
        setting_status.Text = "Press the button for" .. label_text .. "• Esc cancel"
        refresh_bind_buttons()
    end))
end

capture_handler = function(input)
    if not capture_action then return end
    local action = capture_action
    if input.KeyCode == Enum.KeyCode.Escape then
        capture_action = nil
        setting_status.Text = "Cancel button change"
        refresh_bind_buttons()
        return
    end
    if input.KeyCode == Enum.KeyCode.Unknown then return end
    local key_name = input.KeyCode.Name
    if key_name == "Equals" and (input_service:IsKeyDown(Enum.KeyCode.LeftShift)
        or input_service:IsKeyDown(Enum.KeyCode.RightShift)) then
        key_name = "Plus"
    end
    if not valid_key_name(key_name) then return end
    if action ~= "toggleUI" and key_name == keybinds.toggleUI then
        setting_status.Text = "This button is used to open the UI. • Select another button."
        return
    end
    for other_action, old_key in pairs(keybinds) do
        if other_action ~= action and old_key == key_name then
            keybinds[other_action] = "None"
        end
    end
    keybinds[action] = key_name
    capture_action = nil
    refresh_bind_buttons()
    persist_keybinds()
end
refresh_bind_buttons()

local hide_button = Instance.new("TextButton")
hide_button.Name = "HideUI"
hide_button.Size = UDim2.new(1, -24, 0, 34)
hide_button.Position = UDim2.fromOffset(12, 414)
hide_button.BackgroundColor3 = Color3.fromRGB(58, 96, 80)
hide_button.TextColor3 = Color3.new(1, 1, 1)
hide_button.TextSize = 14
hide_button.Text = "Hide UI Now • Press the preset button to open it again."
hide_button.Parent = settings_page
local hide_corner = Instance.new("UICorner")
hide_corner.CornerRadius = UDim.new(0, 7)
hide_corner.Parent = hide_button
table.insert(ballistic_connections, hide_button.Activated:Connect(function()
    panel.Visible = false
end))

local reset_button = Instance.new("TextButton")
reset_button.Name = "ResetKeys"
reset_button.Size = UDim2.new(1, -24, 0, 30)
reset_button.Position = UDim2.fromOffset(12, 457)
reset_button.BackgroundColor3 = Color3.fromRGB(62, 72, 88)
reset_button.TextColor3 = Color3.new(1, 1, 1)
reset_button.TextSize = 13
reset_button.Text = "Restore default button"
reset_button.Parent = settings_page
local reset_corner = Instance.new("UICorner")
reset_corner.CornerRadius = UDim.new(0, 7)
reset_corner.Parent = reset_button
table.insert(ballistic_connections, reset_button.Activated:Connect(function()
    for action, key in pairs(default_keybinds) do keybinds[action] = key end
    capture_action = nil
    refresh_bind_buttons()
    persist_keybinds()
end))

local function make_page_tab(name, label, x)
    local button = Instance.new("TextButton")
    button.Name = name
    button.Size = UDim2.fromOffset(84, 30)
    button.Position = UDim2.fromOffset(x, 8)
    button.BackgroundColor3 = Color3.fromRGB(43, 72, 91)
    button.TextColor3 = Color3.new(1, 1, 1)
    button.TextSize = 13
    button.Text = label
    button.Parent = header
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 7)
    corner.Parent = button
    return button
end

local main_tab = make_page_tab("ESPPageTab", "ESP / Aim", 56)
local armor_tab = make_page_tab("ArmorPageTab", "Armor", 148)
local settings_tab = make_page_tab("SettingsPageTab", "Settings", 240)
local function show_page(page)
    active_page = page
    for _, item in collapsible do
        item.Visible = not collapsed and page == "main"
    end
    armor_page.Visible = not collapsed and page == "armor"
    settings_page.Visible = not collapsed and page == "settings"
    main_tab.BackgroundColor3 = page == "main"
        and Color3.fromRGB(53, 111, 82) or Color3.fromRGB(43, 72, 91)
    armor_tab.BackgroundColor3 = page == "armor"
        and Color3.fromRGB(53, 111, 82) or Color3.fromRGB(43, 72, 91)
    settings_tab.BackgroundColor3 = page == "settings"
        and Color3.fromRGB(53, 111, 82) or Color3.fromRGB(43, 72, 91)
end
table.insert(ballistic_connections, main_tab.Activated:Connect(function() show_page("main") end))
table.insert(ballistic_connections, armor_tab.Activated:Connect(function() show_page("armor") end))
table.insert(ballistic_connections, settings_tab.Activated:Connect(function() show_page("settings") end))
shortcut_actions.reload = function() set_reload_enabled(not reload_enabled) end
shortcut_actions.camera = function() set_follow_enabled(not follow_enabled) end
shortcut_actions.missile = function() set_missile_enabled(not missile_mode.enabled) end
shortcut_actions.tank = function() tank_auto.set(not tank_auto.enabled) end
shortcut_actions.armorInstall = function()
    if getgenv and getgenv()._GoirolaArmorPresets then
        getgenv()._GoirolaArmorPresets.reinstall()
    end
end
show_page("main")
if getgenv then
    getgenv()._GoirolaUnified = {showArmor = function() show_page("armor") end,
        showESP = function() show_page("main") end,
        showSettings = function() show_page("settings") end,
        toggleUI = function() panel.Visible = not panel.Visible end,
        keybinds = keybinds}
end
end
mount_page_tabs()

if getgenv then
    getgenv()._EnemyMinimapCleanup = cleanup
end
