-- Upload this file to Kryptic Vault with V3-iVAL (Pelinda) selected.
-- The Vault injects Pelinda and the service ID before this script runs.
local Players = game:GetService("Players")
local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local scriptUrl = "https://raw.githubusercontent.com/micky2551/MTC/main/MTC.lua"

local previous = playerGui:FindFirstChild("MTCKeySystem")
if previous then previous:Destroy() end

local gui = Instance.new("ScreenGui")
gui.Name = "MTCKeySystem"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 200
gui.Parent = playerGui

local card = Instance.new("Frame")
card.Name = "Card"
card.AnchorPoint = Vector2.new(0.5, 0.5)
card.Position = UDim2.fromScale(0.5, 0.5)
card.Size = UDim2.new(1, -24, 0, 270)
card.BackgroundColor3 = Color3.fromRGB(18, 26, 36)
card.BorderSizePixel = 0
card.Parent = gui
local sizeConstraint = Instance.new("UISizeConstraint")
sizeConstraint.MaxSize = Vector2.new(350, 270)
sizeConstraint.Parent = card
local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(0, 12)
corner.Parent = card
local stroke = Instance.new("UIStroke")
stroke.Color = Color3.fromRGB(65, 102, 126)
stroke.Thickness = 1
stroke.Parent = card

local function label(name, text, y, height, size, color)
    local item = Instance.new("TextLabel")
    item.Name = name
    item.BackgroundTransparency = 1
    item.Position = UDim2.fromOffset(18, y)
    item.Size = UDim2.new(1, -36, 0, height)
    item.Font = Enum.Font.Gotham
    item.TextSize = size
    item.TextColor3 = color
    item.TextXAlignment = Enum.TextXAlignment.Left
    item.TextWrapped = true
    item.Text = text
    item.Parent = card
    return item
end

local title = label("Title", "MTC  /  KEY ACCESS", 17, 28, 19, Color3.fromRGB(240, 249, 255))
title.Font = Enum.Font.GothamBold
local closeButton = Instance.new("TextButton")
closeButton.Name = "Close"
closeButton.AnchorPoint = Vector2.new(1, 0)
closeButton.Position = UDim2.new(1, -12, 0, 11)
closeButton.Size = UDim2.fromOffset(28, 28)
closeButton.BackgroundTransparency = 1
closeButton.Text = "×"
closeButton.TextColor3 = Color3.fromRGB(176, 200, 216)
closeButton.TextSize = 20
closeButton.Font = Enum.Font.GothamBold
closeButton.Parent = card
closeButton.Activated:Connect(function() gui:Destroy() end)
label("Instructions", "Get a key, paste it below, then select Verify key.", 51, 36, 12,
    Color3.fromRGB(169, 197, 214))

local keyInput = Instance.new("TextBox")
keyInput.Name = "KeyInput"
keyInput.Position = UDim2.fromOffset(18, 94)
keyInput.Size = UDim2.new(1, -36, 0, 42)
keyInput.BackgroundColor3 = Color3.fromRGB(31, 44, 59)
keyInput.TextColor3 = Color3.fromRGB(245, 249, 255)
keyInput.PlaceholderColor3 = Color3.fromRGB(147, 169, 184)
keyInput.PlaceholderText = "Paste your Panda key here"
keyInput.Text = ""
keyInput.ClearTextOnFocus = false
keyInput.Font = Enum.Font.Gotham
keyInput.TextSize = 14
keyInput.TextXAlignment = Enum.TextXAlignment.Left
keyInput.Parent = card
local inputCorner = Instance.new("UICorner")
inputCorner.CornerRadius = UDim.new(0, 7)
inputCorner.Parent = keyInput

local function button(name, caption, x, color)
    local item = Instance.new("TextButton")
    item.Name = name
    item.Position = UDim2.new(x, x == 0 and 18 or 5, 0, 151)
    item.Size = UDim2.new(0.5, -23, 0, 39)
    item.BackgroundColor3 = color
    item.TextColor3 = Color3.new(1, 1, 1)
    item.Font = Enum.Font.GothamBold
    item.TextSize = 13
    item.Text = caption
    item.Parent = card
    local round = Instance.new("UICorner")
    round.CornerRadius = UDim.new(0, 7)
    round.Parent = item
    return item
end

local getKeyButton = button("GetKey", "Get key link", 0, Color3.fromRGB(45, 83, 110))
local verifyButton = button("Verify", "Verify key", 0.5, Color3.fromRGB(43, 111, 80))
local status = label("Status", "Waiting for a key", 202, 46, 12,
    Color3.fromRGB(165, 202, 225))

local busy = false
local loaded = false
local function setStatus(message, isError)
    if not gui.Parent then return end
    status.Text = message
    status.TextColor3 = isError and Color3.fromRGB(255, 152, 142)
        or Color3.fromRGB(165, 202, 225)
end
if type(Pelinda) ~= "table" or type(Pelinda.Init) ~= "function"
    or type(Pelinda.GetKeyLink) ~= "function" then
    setStatus("Panda Auth is unavailable. Run this loader through Kryptic Vault.", true)
end

getKeyButton.Activated:Connect(function()
    if type(Pelinda) ~= "table" or type(Pelinda.GetKeyLink) ~= "function" then
        setStatus("Panda Auth is unavailable. Run this loader through Kryptic Vault.", true)
        return
    end
    local ok, link = pcall(Pelinda.GetKeyLink)
    if not ok or type(link) ~= "string" or link == "" then
        setStatus("Could not get the key link. Please try again.", true)
        return
    end
    if type(setclipboard) == "function" then
        local copied = pcall(setclipboard, link)
        if copied then
            setStatus("Key link copied. Open it in your browser, then paste the key here.")
            return
        end
    end
    keyInput.Text = link
    keyInput:CaptureFocus()
    setStatus("Select and copy the link shown above, then replace it with your key.")
end)

local function verifyKey()
    if busy or loaded then return end
    if type(Pelinda) ~= "table" or type(Pelinda.Init) ~= "function" then
        setStatus("Panda Auth is unavailable. Run this loader through Kryptic Vault.", true)
        return
    end
    local key = keyInput.Text:gsub("^%s+", ""):gsub("%s+$", "")
    if key == "" or key:match("^https?://") then
        setStatus("Paste your key before verifying.", true)
        return
    end
    busy = true
    verifyButton.Text = "Checking..."
    setStatus("Checking your key with Panda Auth...")
    task.spawn(function()
        local ok, result = pcall(function()
            return Pelinda.Init({Key = key, SilentMode = false})
        end)
        key = nil
        if not gui.Parent then return end
        if not ok or result == "error!!" then
            setStatus("Connection or configuration error. Try again shortly.", true)
        elseif result == "validated!!" then
            loaded = true
            setStatus("Key accepted. Loading MTC...")
            local ran, runError = pcall(function()
                loadstring(game:HttpGet(scriptUrl))()
            end)
            if ran then
                gui:Destroy()
                return
            end
            loaded = false
            setStatus("MTC failed to load: " .. tostring(runError), true)
        else
            setStatus("Invalid or expired key. Get a new key and try again.", true)
        end
        busy = false
        verifyButton.Text = "Verify key"
    end)
end

verifyButton.Activated:Connect(verifyKey)
keyInput.FocusLost:Connect(function(enterPressed)
    if enterPressed then verifyKey() end
end)
