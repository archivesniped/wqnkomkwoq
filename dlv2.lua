-- dino life hub v0.8
-- loader

repeat task.wait() until game:IsLoaded()
if not game:GetService("Players").LocalPlayer then
    repeat task.wait() until game:GetService("Players").LocalPlayer -- wait til loaded in game
end

local plr = game:GetService("Players").LocalPlayer
repeat task.wait() until plr.Character or plr.CharacterAdded:Wait() -- additional check wait til loaded in game

-- fps uncap
pcall(function()
    setfpscap(999) -- shouldnt be needed anymore
end)

-- services
local rs = game:GetService("ReplicatedStorage")
local uis = game:GetService("UserInputService")
local runserv = game:GetService("RunService")
local players = game:GetService("Players")
local http = game:GetService("HttpService")
local workspace = game:GetService("Workspace")

-- player stuff
local char = plr.Character or plr.CharacterAdded:Wait()
local cam = workspace.CurrentCamera

-- check if drawing works
local drawingWorks = pcall(function()
    return Drawing.new("Text") -- ik shitty, but will replace soon
end)
if not drawingWorks then
    warn("drawing api not available, esp disabled")
end

-- config
local cfg = {
    codes = {"LONG_NECK", "SPINO", "STEGO", "RELEASE"}, -- codes expired (i think)
    hitboxUpdateRate = 5,
    cacheDuration = 300,
    respawnWaitTime = 2,
    windowSize = UDim2.fromOffset(580, 460),
    tabWidth = 160
}

-- state
local state = {
    initialized = false,
    charLoaded = false,
    combat = {
        killAura = {on = false, range = 50, delay = 0.1, lastAtk = 0, whitelist = {}, key = Enum.KeyCode.Q},
        hitbox = {on = false, size = 15, lastUpd = 0},
        antiRagdoll = {on = false, conn = nil},
        antiGrab = {on = false, delay = 0, conn = nil}
    },
    movement = {
        speed = {on = false, val = 60, conn = nil},
        fly = {on = false, speed = 50, conn = nil}
    },
    autoTask = {
        on = false,
        mode = "Auto Distance",
        speed = 50,
        conn = nil,
        phase = "Up",
        startPos = nil,
        distance = 200
    },
    stats = {
        infStam = false,
        stamHooked = false,
        autoEat = false,
        autoDrink = false
    },
    visuals = {
        esp = {
            on = false,
            dist = 500,
            xOff = 0,
            yOff = -50,
            fontSize = 15,
            drawings = {},
            lastUpd = 0
        }
    }
}

-- utils
local utils = {
    cache = {data = {}, timestamps = {}}
}

function utils.clamp(val, min, max)
    return math.max(min, math.min(max, val))
end

function utils.safeDisconnect(conn)
    if conn then
        pcall(function()
            conn:Disconnect()
        end)
    end
    return nil
end

function utils.getCharComponents(player)
    player = player or plr
    local c = player.Character
    if not c or not c.Parent then return nil end

    local hum = c:FindFirstChildWhichIsA("Humanoid")
    local root = c:FindFirstChild("HumanoidRootPart")

    if hum and root and root.Parent then
        return {char = c, hum = hum, root = root}
    end
    return nil
end

function utils.waitForChar(player, timeout)
    player = player or plr
    timeout = timeout or 10
    local start = tick()

    while tick() - start < timeout do
        local comp = utils.getCharComponents(player)
        if comp then return comp end
        task.wait(0.1)
    end
    return nil
end

function utils.validateStr(str)
    return str and type(str) == "string" and str ~= ""
end

function utils.cachedFind(parent, childName, duration)
    duration = duration or 60
    local key = tostring(parent) .. "_" .. childName
    local now = tick()

    if utils.cache.data[key] and (now - (utils.cache.timestamps[key] or 0)) < duration then
        local cached = utils.cache.data[key]
        if cached and cached.Parent then return cached end
    end

    local child = parent:FindFirstChild(childName)
    if child then
        utils.cache.data[key] = child
        utils.cache.timestamps[key] = now
    end
    return child
end

-- combat
local combat = {}

function combat.findTarget()
    local myComp = utils.getCharComponents(plr)
    if not myComp or not myComp.root then return nil end

    local nearest, shortest = nil, math.huge

    for _, p in ipairs(players:GetPlayers()) do
        if p ~= plr and not state.combat.killAura.whitelist[p.Name] then
            local comp = utils.getCharComponents(p)

            if comp and comp.hum and comp.root and comp.hum.Health > 0 then
                local dist = (myComp.root.Position - comp.root.Position).Magnitude

                if dist <= state.combat.killAura.range and dist < shortest then
                    nearest, shortest = comp.hum, dist
                end
            end
        end
    end
    return nearest
end

function combat.attack()
    if not state.combat.killAura.on or not state.charLoaded then return end

    local now = tick()
    if now - state.combat.killAura.lastAtk < state.combat.killAura.delay then return end

    local target = combat.findTarget()
    if target then
        local atkRemote = utils.cachedFind(rs, "AttackHandlerRemoteEvent") -- main attkhandler
        if atkRemote then
            pcall(function()
                atkRemote:FireServer(target)
            end)
            state.combat.killAura.lastAtk = now
        end
    end
end

function combat.expandHitbox()
    if not state.combat.hitbox.on or not state.charLoaded then return end

    local now = tick()
    if now - state.combat.hitbox.lastUpd < cfg.hitboxUpdateRate then return end
    state.combat.hitbox.lastUpd = now

    for _, p in ipairs(players:GetPlayers()) do
        if p ~= plr and p.Character then
            local ragdoll = p.Character:FindFirstChild("RagdollColliderParts") -- really shitty way but it works // NOT VISIBLE
            if ragdoll then
                for _, part in ipairs(ragdoll:GetChildren()) do
                    if part:IsA("BasePart") and part.Parent then
                        pcall(function()
                            part.Size = Vector3.new(state.combat.hitbox.size, state.combat.hitbox.size, state.combat.hitbox.size)
                            part.CanCollide = false
                            part.Massless = true
                        end)
                    end
                end
            end
        end
    end
end

function combat.toggleAntiRagdoll(enabled)
    state.combat.antiRagdoll.on = enabled
    state.combat.antiRagdoll.conn = utils.safeDisconnect(state.combat.antiRagdoll.conn)

    if enabled and state.charLoaded then
        local comp = utils.getCharComponents(plr)
        if comp and comp.hum then
            state.combat.antiRagdoll.conn = comp.hum.StateChanged:Connect(function(_, newState)
                if newState == Enum.HumanoidStateType.Ragdoll and state.combat.antiRagdoll.on then
                    pcall(function()
                        comp.hum:ChangeState(Enum.HumanoidStateType.GettingUp)
                    end)
                end
            end)
        end
    end
end

function combat.setupAntiGrab()
    state.combat.antiGrab.conn = utils.safeDisconnect(state.combat.antiGrab.conn)

    local remote = utils.cachedFind(rs, "LatchedPlayersNotifyRemoteEvent")
    if remote then
        state.combat.antiGrab.conn = remote.OnClientEvent:Connect(function()
            if state.combat.antiGrab.on then
                task.delay(state.combat.antiGrab.delay, function()
                    pcall(function()
                        remote:FireServer()
                    end)
                end)
            end
        end)
    end
end

-- stats
local stats = {}

function stats.hookStamina()
    if state.stats.stamHooked or not state.stats.infStam or not state.charLoaded then return end

    local path = plr.PlayerScripts
    path = path and path:FindFirstChild("AnimalGameFramework")
    path = path and path:FindFirstChild("StatsHandler")
    path = path and path:FindFirstChild("StaminaHandler")

    if not path or not path:IsA("ModuleScript") then return end

    local success, mod = pcall(require, path)
    if not success or type(mod) ~= "table" then return end

    if mod.Setup then
        local origSetup = mod.Setup
        mod.Setup = function(...)
            local result = origSetup(...)
            stats.setStamMax()
            return result
        end
    end

    mod._loopEnabled = false
    state.stats.stamHooked = true
end

function stats.setStamMax()
    if not state.stats.infStam or not state.charLoaded then return end

    local comp = utils.getCharComponents(plr)
    if not comp or not comp.hum then return end

    pcall(function()
        local attrs = comp.hum:GetAttributes()

        for name, val in pairs(attrs) do
            if type(val) == "number" and name:lower():find("stamina") then
                if name:lower():find("max") then
                    local currName = name:gsub("[Mm]ax", ""):gsub("[Mm]aximum", "")
                    if attrs[currName] then
                        comp.hum:SetAttribute(currName, val) -- hook stamina
                    end
                else
                    for maxName, maxVal in pairs(attrs) do
                        if type(maxVal) == "number" and maxName:lower():find("max") and maxName:lower():find("stamina") then
                            comp.hum:SetAttribute(name, maxVal)
                            break
                        end
                    end
                end
            end
        end
    end)
end

function stats.maintainEat()
    if not state.stats.autoEat or not state.charLoaded then return end

    pcall(function()
        local askRemote = utils.cachedFind(rs, "AskServerToSetSubStateRemoteFunction")
        if askRemote then
            askRemote:InvokeServer("Eating")
        end

        local insectRemote = utils.cachedFind(rs, "InsectEatingRemoteEvent")
        if insectRemote then
            insectRemote:FireServer()
        end
    end)
end

function stats.maintainDrink()
    if not state.stats.autoDrink or not state.charLoaded then return end

    pcall(function()
        local askRemote = utils.cachedFind(rs, "AskServerToSetSubStateRemoteFunction")
        if askRemote then
            askRemote:InvokeServer("Drinking")
        end
    end)
end

-- movement
local movement = {}

function movement.applySpeed()
    state.movement.speed.conn = utils.safeDisconnect(state.movement.speed.conn)

    local comp = utils.getCharComponents(plr)
    if not comp or not comp.hum or not comp.root then return end

    comp.hum.WalkSpeed = state.movement.speed.on and 0 or 16

    if state.movement.speed.on and state.charLoaded then
        state.movement.speed.conn = runserv.RenderStepped:Connect(function()
            if not state.movement.speed.on then return end

            local currComp = utils.getCharComponents(plr)
            if not currComp or not currComp.char.Parent then
                movement.applySpeed()
                return
            end

            local moveDir = currComp.hum.MoveDirection
            if moveDir.Magnitude > 0 then
                pcall(function()
                    local vel = currComp.root.AssemblyLinearVelocity
                    currComp.root.AssemblyLinearVelocity = Vector3.new(
                        moveDir.X * state.movement.speed.val,
                        vel.Y,
                        moveDir.Z * state.movement.speed.val
                    )
                end)
            end
        end)
    end
end

function movement.applyFly()
    state.movement.fly.conn = utils.safeDisconnect(state.movement.fly.conn)

    local comp = utils.getCharComponents(plr)
    if not comp or not comp.hum or not comp.root then return end

    if state.movement.fly.on and state.charLoaded then
        comp.hum.AutoRotate = false

        state.movement.fly.conn = runserv.RenderStepped:Connect(function()
            if not state.movement.fly.on then return end

            local currComp = utils.getCharComponents(plr)
            if not currComp or not currComp.char.Parent then
                movement.applyFly()
                return
            end

            pcall(function()
                local moveDir = currComp.hum.MoveDirection
                local vertical = 0

                if uis:IsKeyDown(Enum.KeyCode.Space) then
                    vertical = vertical + 1
                end
                if uis:IsKeyDown(Enum.KeyCode.LeftShift) then
                    vertical = vertical - 1
                end

                currComp.root.AssemblyLinearVelocity = Vector3.new(
                    moveDir.X * state.movement.fly.speed,
                    vertical * state.movement.fly.speed,
                    moveDir.Z * state.movement.fly.speed
                )
            end)
        end)
    else
        comp.hum.AutoRotate = true
    end
end

-- auto task
local autoTask = {}

function autoTask.startDistance()
    if state.autoTask.on then return end
    state.autoTask.on = true

    local comp = utils.getCharComponents(plr)
    if not comp or not comp.root then
        state.autoTask.on = false
        return
    end

    state.autoTask.startPos = comp.root.Position
    state.autoTask.phase = "Up"

    state.autoTask.conn = runserv.RenderStepped:Connect(function()
        if not state.autoTask.on then return end

        local currComp = utils.getCharComponents(plr)
        if not currComp or not currComp.root or not currComp.root.Parent then
            autoTask.stop()
            return
        end

        pcall(function()
            local curr = currComp.root.Position
            local target

            if state.autoTask.phase == "Up" then
                target = state.autoTask.startPos + Vector3.new(0, 250, 0)
            elseif state.autoTask.phase == "Forward" then
                target = state.autoTask.startPos + currComp.root.CFrame.LookVector * state.autoTask.distance
            else
                target = state.autoTask.startPos - currComp.root.CFrame.LookVector * state.autoTask.distance
            end

            local dir = target - curr
            if dir.Magnitude < 2 then
                state.autoTask.phase = state.autoTask.phase == "Up" and "Forward" or (state.autoTask.phase == "Forward" and "Backward" or "Forward")
                state.autoTask.startPos = currComp.root.Position
            else
                currComp.root.AssemblyLinearVelocity = dir.Unit * state.autoTask.speed
            end
        end)
    end)
end

function autoTask.startSwim()
    if state.autoTask.on then return end
    state.autoTask.on = true

    local comp = utils.getCharComponents(plr)
    if not comp or not comp.root then
        state.autoTask.on = false
        return
    end

    pcall(function()
        comp.root.CFrame = comp.root.CFrame * CFrame.new(0, -15, 0)
    end)
    task.wait(1)

    comp = utils.getCharComponents(plr)
    if not comp or not comp.root then
        state.autoTask.on = false
        return
    end

    state.autoTask.startPos = comp.root.Position
    state.autoTask.phase = "Forward"

    local fwdPos = state.autoTask.startPos + comp.root.CFrame.LookVector * 200
    local backPos = state.autoTask.startPos

    state.autoTask.conn = runserv.RenderStepped:Connect(function()
        if not state.autoTask.on then return end

        local currComp = utils.getCharComponents(plr)
        if not currComp or not currComp.root or not currComp.root.Parent then
            autoTask.stop()
            return
        end

        pcall(function()
            local target = state.autoTask.phase == "Forward" and fwdPos or backPos
            local dir = target - currComp.root.Position

            if dir.Magnitude < 2 then
                state.autoTask.phase = state.autoTask.phase == "Forward" and "Backward" or "Forward"
            else
                currComp.root.AssemblyLinearVelocity = dir.Unit * state.autoTask.speed
            end
        end)
    end)
end

function autoTask.stop()
    state.autoTask.on = false
    state.autoTask.phase = "Up"
    state.autoTask.conn = utils.safeDisconnect(state.autoTask.conn)

    local comp = utils.getCharComponents(plr)
    if comp and comp.root and comp.root.Parent then
        pcall(function()
            local vel = comp.root.AssemblyLinearVelocity
            comp.root.AssemblyLinearVelocity = Vector3.new(0, vel.Y, 0)

            if state.autoTask.mode == "Auto Swim" then
                comp.root.CFrame = comp.root.CFrame * CFrame.new(0, 20, 0)
            end
        end)
    end
end

-- esp
local esp = {}

local updateRate = 1/60
local textUpdateRate = 0.1
local cleanupRate = 3

local espCache = {
    playerData = {},
    lastFullUpdate = 0
}

function esp.create(player)
    if not drawingWorks or state.visuals.esp.drawings[player] then return end

    pcall(function()
        local text = Drawing.new("Text")
        text.Center = true
        text.Outline = true
        text.Font = 2
        text.Color = Color3.fromRGB(255, 255, 255)
        text.Visible = false

        state.visuals.esp.drawings[player] = text
    end)
end

function esp.remove(player)
    local drawing = state.visuals.esp.drawings[player]
    if drawing then
        pcall(function()
            drawing:Remove()
        end)
        state.visuals.esp.drawings[player] = nil
    end
    espCache.playerData[player] = nil
end

function esp.clearAll()
    for player, drawing in pairs(state.visuals.esp.drawings) do
        pcall(function()
            drawing:Remove()
        end)
    end
    state.visuals.esp.drawings = {}
    espCache.playerData = {}
end

function esp.update()
    if not drawingWorks or not state.visuals.esp.on or not state.charLoaded then
        for _, drawing in pairs(state.visuals.esp.drawings) do
            if drawing then drawing.Visible = false end
        end
        return
    end

    local now = tick()
    local dt = now - (state.visuals.esp.lastUpd or now)
    
    if dt < updateRate then return end
    state.visuals.esp.lastUpd = now

    local myComp = utils.getCharComponents(plr)
    if not myComp or not myComp.root then return end

    local myPos = myComp.root.Position
    local vpSize = cam.ViewportSize
    local maxDist = state.visuals.esp.dist
    local xOff = state.visuals.esp.xOff
    local yOff = state.visuals.esp.yOff
    local fSize = state.visuals.esp.fontSize

    local plrs = players:GetPlayers()

    for i = 1, #plrs do
        local p = plrs[i]
        
        if p ~= plr then
            if not state.visuals.esp.drawings[p] then
                esp.create(p)
            end

            local drawing = state.visuals.esp.drawings[p]

            if drawing then
                if not espCache.playerData[p] then
                    espCache.playerData[p] = {lastTextUpdate = 0}
                end
                
                local cache = espCache.playerData[p]
                local comp = utils.getCharComponents(p)

                if comp and comp.hum and comp.root and comp.hum.Health > 0 then
                    local worldPos = comp.root.Position
                    local dist = (myPos - worldPos).Magnitude

                    if dist <= maxDist then
                        local screenPos, onScreen = cam:WorldToViewportPoint(worldPos)

                        if onScreen and screenPos.Z > 0 then
                            local finalX = screenPos.X + xOff
                            local finalY = screenPos.Y + yOff
                            
                            finalX = utils.clamp(finalX, 0, vpSize.X)
                            finalY = utils.clamp(finalY, 0, vpSize.Y)
                            
                            drawing.Position = Vector2.new(finalX, finalY)
                            
                            if (now - cache.lastTextUpdate) >= textUpdateRate then
                                drawing.Text = string.format(
                                    "%s\n%d/%d HP\n%d Studs",
                                    p.Name,
                                    math.floor(comp.hum.Health),
                                    math.floor(comp.hum.MaxHealth),
                                    math.floor(dist)
                                )
                                cache.lastTextUpdate = now
                            end
                            
                            drawing.Size = fSize
                            drawing.Visible = true
                        else
                            drawing.Visible = false
                        end
                    else
                        drawing.Visible = false
                    end
                else
                    drawing.Visible = false
                end
            end
        end
    end

    if (now - espCache.lastFullUpdate) >= cleanupRate then
        espCache.lastFullUpdate = now
        
        for p in pairs(state.visuals.esp.drawings) do
            if not p.Parent or not players:FindFirstChild(p.Name) then
                esp.remove(p)
            end
        end
    end
end

function esp.initSmooth()
    if state.visuals.esp.renderConn then
        state.visuals.esp.renderConn:Disconnect()
    end
    
    state.visuals.esp.renderConn = runserv.RenderStepped:Connect(function()
        local success, err = pcall(esp.update)
        if not success then
            warn("esp error:", err)
        end
    end)
end

function esp.disableSmooth()
    if state.visuals.esp.renderConn then
        state.visuals.esp.renderConn:Disconnect()
        state.visuals.esp.renderConn = nil
    end
end

esp.initSmooth()

-- respawn handler
local respawn = {}

function respawn.onCharAdded(newChar)
    state.charLoaded = false
    char = newChar

    esp.clearAll()
    utils.cache.data = {}
    utils.cache.timestamps = {}
    state.stats.stamHooked = false

    local comp = utils.waitForChar(plr, 10)
    if not comp then
        warn("char components failed to load")
        return
    end

    task.wait(cfg.respawnWaitTime)
    state.charLoaded = true

    print("char loaded, reapplying features")

    task.spawn(function()
        if state.movement.speed.on then
            movement.applySpeed()
        end

        if state.movement.fly.on then
            movement.applyFly()
        end

        if state.combat.antiRagdoll.on then
            combat.toggleAntiRagdoll(true)
        end

        combat.setupAntiGrab()

        if state.autoTask.on then
            local mode = state.autoTask.mode
            autoTask.stop()
            task.wait(0.5)

            if mode == "Auto Distance" then
                autoTask.startDistance()
            else
                autoTask.startSwim()
            end
        end
    end)
end

function respawn.setup()
    plr.CharacterAdded:Connect(respawn.onCharAdded)

    if plr.Character then
        task.spawn(function()
            respawn.onCharAdded(plr.Character)
        end)
    end
end

-- ui
local ui = {}

function ui.init()
    local Fluent = loadstring(game:HttpGet("https://github.com/dawid-scripts/Fluent/releases/latest/download/Main.lua"))()
    local SaveManager = loadstring(game:HttpGet("https://raw.githubusercontent.com/dawid-scripts/Fluent/master/Addons/SaveManager.lua"))()
    local InterfaceManager = loadstring(game:HttpGet("https://raw.githubusercontent.com/dawid-scripts/Fluent/master/Addons/InterfaceManager.lua"))()

    local win = Fluent:CreateWindow({
        Title = "Solar Hub | v0.8",
        SubTitle = "Premium",
        TabWidth = cfg.tabWidth,
        Size = cfg.windowSize,
        Acrylic = true,
        Theme = "Dark",
        MinimizeKey = Enum.KeyCode.LeftControl
    })

    local tabs = {
        home = win:AddTab({Title = "Home", Icon = "home"}),
        auto = win:AddTab({Title = "Auto Farm", Icon = "bot"}),
        combat = win:AddTab({Title = "Combat", Icon = "swords"}),
        visuals = win:AddTab({Title = "Visuals", Icon = "moon"}),
        movement = win:AddTab({Title = "Movement", Icon = "gauge"}),
        misc = win:AddTab({Title = "Miscellaneous", Icon = "folder"}),
        settings = win:AddTab({Title = "Settings", Icon = "settings"})
    }

    -- home tab
    tabs.home:AddParagraph({Title = "Developers", Content = "\nfedarel - dev\n1vfx - dev\nmemorycorrupted - dev"})
    tabs.home:AddParagraph({Title = "Discord", Content = "discord.gg/P8QhMazhAG"})
    tabs.home:AddButton({
        Title = "Redeem All Codes",
        Callback = function()
            for _, code in ipairs(cfg.codes) do
                pcall(function()
                    rs.ClaimCodeRemoteFunction:InvokeServer(code)
                    Fluent:Notify({Title = "Code Redeemed", Content = code, Duration = 3})
                end)
                task.wait(0.2)
            end
        end
    })

    -- auto farm tab
    local autoToggle = tabs.auto:AddToggle("AutoTaskToggle", {Title = "Auto Task", Default = false})
    tabs.auto:AddSlider("AutoTaskSpeedSlider", {
        Title = "Task Speed",
        Default = 50,
        Min = 1,
        Max = 95,
        Rounding = 0,
        Callback = function(v)
            state.autoTask.speed = v
        end
    })
    tabs.auto:AddSlider("AutoTaskDistance", {
        Title = "Travel Distance",
        Default = 200,
        Min = 50,
        Max = 500,
        Rounding = 0,
        Callback = function(v)
            state.autoTask.distance = v
        end
    })
    local taskDrop = tabs.auto:AddDropdown("TaskDropdown", {
        Title = "Task Mode",
        Values = {"Auto Distance", "Auto Swim"},
        Multi = false,
        Default = 1
    })
    taskDrop:SetValue("Auto Distance")

    autoToggle:OnChanged(function(enabled)
        state.autoTask.mode = taskDrop.Value
        if enabled then
            if not state.charLoaded then
                Fluent:Notify({Title = "Error", Content = "Please wait for character to load", Duration = 3})
                autoToggle:SetValue(false)
                return
            end
            if state.autoTask.mode == "Auto Distance" then
                autoTask.startDistance()
            else
                autoTask.startSwim()
            end
        else
            autoTask.stop()
        end
    end)

    -- combat tab
    local kaToggle = tabs.combat:AddToggle("KillAuraToggle", {
        Title = "Kill Aura",
        Default = false,
        Callback = function(v)
            state.combat.killAura.on = v
        end
    })

    tabs.combat:AddKeybind("KillAuraKeybind", {
        Title = "Kill Aura Keybind",
        Default = "Q",
        Callback = function()
            state.combat.killAura.on = not state.combat.killAura.on
            kaToggle:SetValue(state.combat.killAura.on)

            Fluent:Notify({
                Title = "Kill Aura",
                Content = state.combat.killAura.on and "Enabled" or "Disabled",
                Duration = 2
            })
        end
    })
    tabs.combat:AddSlider("KillAuraRange", {
        Title = "Aura Range",
        Default = 50,
        Min = 1,
        Max = 100,
        Rounding = 1,
        Callback = function(v)
            state.combat.killAura.range = v
        end
    })
    tabs.combat:AddSlider("KillAuraDelay", {
        Title = "Aura Delay",
        Default = 1,
        Min = 0.75,
        Max = 5,
        Rounding = 2,
        Callback = function(v)
            state.combat.killAura.delay = v
        end
    })

    tabs.combat:AddParagraph({
        Title = "Kill Aura Guide",
        Content = "If kill aura doesn't work, adjust delay until it does."
    })

    local plrWhitelistDrop
    local function refreshPlrList()
        local names = {}
        for _, p in ipairs(players:GetPlayers()) do
            if p ~= plr then
                table.insert(names, p.Name)
            end
        end
        if plrWhitelistDrop then
            plrWhitelistDrop:SetValues(names)
        end
    end

    tabs.combat:AddButton({
        Title = "Refresh Whitelist",
        Callback = function()
            refreshPlrList()
            Fluent:Notify({Title = "Refreshed", Content = "Player list updated", Duration = 2})
        end
    })
    plrWhitelistDrop = tabs.combat:AddDropdown("WhitelistDropdown", {
        Title = "Kill Aura Whitelist",
        Values = {},
        Multi = true,
        Default = {}
    })
    plrWhitelistDrop:OnChanged(function(v)
        table.clear(state.combat.killAura.whitelist)
        for name, sel in pairs(v) do
            if sel then
                state.combat.killAura.whitelist[name] = true
            end
        end
    end)
    refreshPlrList()

    tabs.combat:AddToggle("HitboxToggle", {
        Title = "Hitbox Expander",
        Default = false,
        Callback = function(v)
            state.combat.hitbox.on = v
        end
    })
    tabs.combat:AddSlider("HitboxSizeSlider", {
        Title = "Hitbox Size",
        Default = 15,
        Min = 1,
        Max = 100,
        Rounding = 0,
        Callback = function(v)
            state.combat.hitbox.size = v
        end
    })
    tabs.combat:AddToggle("AntiRagdollToggle", {
        Title = "Anti Ragdoll",
        Default = false,
        Callback = function(v)
            combat.toggleAntiRagdoll(v)
        end
    })
    tabs.combat:AddToggle("AntiGrab", {
        Title = "Anti Grab",
        Default = false,
        Callback = function(v)
            state.combat.antiGrab.on = v
        end
    })
    tabs.combat:AddSlider("AntiGrabDelay", {
        Title = "Anti Grab Delay",
        Default = 0,
        Min = 0,
        Max = 5,
        Rounding = 1,
        Callback = function(v)
            state.combat.antiGrab.delay = v
        end
    })

    -- visuals tab
    if not drawingWorks then
        tabs.visuals:AddParagraph({
            Title = "ESP Unavailable",
            Content = "Drawing API not supported on this executor"
        })
    else
        tabs.visuals:AddToggle("ESPEnabled", {
            Title = "ESP",
            Default = false,
            Callback = function(v)
                state.visuals.esp.on = v
                if not v then
                    esp.clearAll()
                end
            end
        })
        tabs.visuals:AddSlider("ESPDistance", {
            Title = "ESP Distance",
            Default = 500,
            Min = 1,
            Max = 2500,
            Rounding = 1,
            Callback = function(v)
                state.visuals.esp.dist = tonumber(v) or 500
            end
        })
        tabs.visuals:AddSlider("ESP_XOffset", {
            Title = "ESP X Offset",
            Default = 0,
            Min = -100,
            Max = 100,
            Rounding = 1,
            Callback = function(v)
                state.visuals.esp.xOff = v
            end
        })
        tabs.visuals:AddSlider("ESP_YOffset", {
            Title = "ESP Y Offset",
            Default = -50,
            Min = -100,
            Max = 100,
            Rounding = 1,
            Callback = function(v)
                state.visuals.esp.yOff = v
            end
        })
        tabs.visuals:AddSlider("ESPFontSize", {
            Title = "ESP Font Size",
            Default = 15,
            Min = 5,
            Max = 25,
            Rounding = 1,
            Callback = function(v)
                state.visuals.esp.fontSize = v
            end
        })
    end

    -- movement tab
    local speedToggle = tabs.movement:AddToggle("SpeedToggle", {Title = "Speed", Default = false})
    speedToggle:OnChanged(function(v)
        if v and not state.charLoaded then
            Fluent:Notify({Title = "Error", Content = "Please wait for character to load", Duration = 3})
            speedToggle:SetValue(false)
            return
        end
        state.movement.speed.on = v
        movement.applySpeed()
    end)
    tabs.movement:AddSlider("SpeedSlider", {
        Title = "Speed Value",
        Default = 60,
        Min = 1,
        Max = 95,
        Rounding = 0,
        Callback = function(v)
            state.movement.speed.val = v
            if state.movement.speed.on then
                movement.applySpeed()
            end
        end
    })

    local flyToggle = tabs.movement:AddToggle("FlyToggle", {Title = "Fly", Default = false})
    flyToggle:OnChanged(function(v)
        if v and not state.charLoaded then
            Fluent:Notify({Title = "Error", Content = "Please wait for character to load", Duration = 3})
            flyToggle:SetValue(false)
            return
        end
        state.movement.fly.on = v
        movement.applyFly()
    end)
    tabs.movement:AddSlider("FlySlider", {
        Title = "Fly Speed",
        Default = 50,
        Min = 1,
        Max = 95,
        Rounding = 0,
        Callback = function(v)
            state.movement.fly.speed = v
        end
    })

    -- misc tab
    tabs.misc:AddToggle("InfiniteStamina", {
        Title = "Infinite Stamina",
        Default = false,
        Callback = function(v)
            state.stats.infStam = v
            state.stats.stamHooked = false
        end
    })
    tabs.misc:AddToggle("AutoEat", {
        Title = "Auto Eat",
        Default = false,
        Callback = function(v)
            state.stats.autoEat = v
        end
    })
    tabs.misc:AddToggle("AutoDrink", {
        Title = "Auto Drink",
        Default = false,
        Callback = function(v)
            state.stats.autoDrink = v
        end
    })
    tabs.misc:AddButton({
        Title = "Instant Reset",
        Description = "Reset without cooldown",
        Callback = function()
            local comp = utils.getCharComponents(plr)
            if comp and comp.hum and comp.hum.Health > 0 then
                pcall(function()
                    comp.hum:ChangeState(Enum.HumanoidStateType.Dead)
                end)
            end
        end
    })
    tabs.misc:AddButton({
        Title = "Rejoin Server",
        Description = "Rejoin the current server",
        Callback = function()
            pcall(function()
                game:GetService("TeleportService"):TeleportToPlaceInstance(game.PlaceId, game.JobId, plr)
            end)
        end
    })

    -- settings tab
    SaveManager:SetLibrary(Fluent)
    InterfaceManager:SetLibrary(Fluent)
    SaveManager:IgnoreThemeSettings()
    SaveManager:SetIgnoreIndexes({})
    InterfaceManager:SetFolder("SolarHub")
    SaveManager:SetFolder("SolarHub/DinoLife")
    InterfaceManager:BuildInterfaceSection(tabs.settings)
    SaveManager:BuildConfigSection(tabs.settings)

    win:SelectTab(1)
    Fluent:Notify({Title = "Solar Hub Loaded", Content = "Premium v0.8", Duration = 5})

    task.delay(1, function()
        SaveManager:LoadAutoloadConfig()
    end)

    return win
end

-- event connections
local function setupEvents()
    players.PlayerRemoving:Connect(function(p)
        esp.remove(p)
    end)

    runserv.Heartbeat:Connect(function()
        if not state.charLoaded then return end

        pcall(combat.attack)
        pcall(combat.expandHitbox)
        pcall(stats.hookStamina)
        pcall(stats.setStamMax)
        pcall(stats.maintainEat)
        pcall(stats.maintainDrink)
    end)

    runserv.RenderStepped:Connect(function()
        pcall(esp.update)
    end)

    combat.setupAntiGrab()
end

-- init
local function init()
    print([[

 ____        _              _   _       _       ____                     _                 
/ ___|  ___ | | __ _ _ __  | | | |_   _| |__   |  _ \ _ __ ___ _ __ ___ (_)_   _ _ __ ___  
\___ \ / _ \| |/ _` | '__| | |_| | | | | '_ \  | |_) | '__/ _ \ '_ ` _ \| | | | | '_ ` _ \ 
 ___) | (_) | | (_| | |    |  _  | |_| | |_) | |  __/| | |  __/ | | | | | | |_| | | | | | |
|____/ \___/|_|\__,_|_|    |_| |_|\__,_|_.__/  |_|   |_|  \___|_| |_| |_|_|\__,_|_| |_| |_|
                                                                                             
    v0.8 - Dino Life Premium
    ]])

    print("setting up respawn handler")
    respawn.setup()

    print("waiting for character")
    local initComp = utils.waitForChar(plr, 15)
    if not initComp then
        warn("failed to load char components")
        plr:Kick("Character failed to load properly")
        return
    end

    task.wait(cfg.respawnWaitTime)
    state.charLoaded = true
    print("character loaded")

    print("setting up events")
    setupEvents()

    print("initializing ui")
    ui.init()

    state.initialized = true
    print("solar hub fully initialized")
end

-- run
local success, err = pcall(init)
if not success then
    warn("initialization failed:", err)
    plr:Kick("Initialization error: " .. tostring(err)) -- final error check
end
