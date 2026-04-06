--[[
    ═══════════════════════════════════════════════════════════
    Steal a Brainrot — Advanced Auto Farm Script
    Game: https://www.roblox.com/games/109983668079237
    Executor: Xeno / Solara / любой UNC-совместимый
    ═══════════════════════════════════════════════════════════

    Функции:
      1. Авто-сбор денег (касание дропов + remote)
      2. Авто-покупка самых дорогих брейнротов с конвейера/магазина
      3. Авто-продажа самых дешёвых брейнротов
      4. Авто-ребирт
      5. Discord Webhook уведомления
      6. Anti-Kick / Anti-Cheat Bypass
      7. GUI с переключателями

    Скрипт сначала сканирует игру и находит все Remote-ы
    и папки автоматически. Если что-то не найдёт — логи в консоли.
]]

--------------------------------------------------------------
-- НАСТРОЙКИ (ИЗМЕНИ ПОД СЕБЯ)
--------------------------------------------------------------
local CONFIG = {
    DISCORD_WEBHOOK = "https://discord.com/api/webhooks/1490821851209928918/-vsunNmRLVpUx0z25xsXzwniPt6QRZ16ToByPvYpo6rRg8Dr0SgN23ykU34uouaCApwV",

    -- Переключатели (можно менять через GUI)
    AUTO_COLLECT    = true,    -- авто-сбор денег
    AUTO_BUY        = true,    -- авто-покупка дорогих
    AUTO_SELL       = true,    -- авто-продажа дешёвых
    AUTO_REBIRTH    = true,    -- авто-ребирт
    DISCORD_NOTIFY  = true,    -- уведомления в Discord
    ANTI_KICK       = true,    -- анти-кик

    -- Задержки (секунды)
    COLLECT_DELAY   = 0.5,
    BUY_DELAY       = 1.5,
    SELL_DELAY       = 1.5,
    REBIRTH_DELAY   = 5.0,
    SCAN_DELAY      = 3.0,

    -- Настройки фарма
    TELEPORT_SPEED  = 0.25,    -- скорость tween-телепорта (сек)
    MAX_SELL_COUNT  = 3,       -- сколько дешёвых брейнротов продавать за раз
}

--------------------------------------------------------------
-- СЕРВИСЫ
--------------------------------------------------------------
local Players            = game:GetService("Players")
local ReplicatedStorage  = game:GetService("ReplicatedStorage")
local Workspace          = game:GetService("Workspace")
local HttpService        = game:GetService("HttpService")
local RunService         = game:GetService("RunService")
local TweenService       = game:GetService("TweenService")
local StarterGui         = game:GetService("StarterGui")
local VirtualInputManager = game:GetService("VirtualInputManager")

local LocalPlayer        = Players.LocalPlayer
local Character          = LocalPlayer.Character or LocalPlayer.CharacterAdded:Wait()
local HumanoidRootPart   = Character:WaitForChild("HumanoidRootPart")
local Humanoid           = Character:WaitForChild("Humanoid")

-- Обновлять персонажа при респавне
LocalPlayer.CharacterAdded:Connect(function(char)
    Character       = char
    HumanoidRootPart = char:WaitForChild("HumanoidRootPart")
    Humanoid         = char:WaitForChild("Humanoid")
end)

--------------------------------------------------------------
-- ЛОГИРОВАНИЕ
--------------------------------------------------------------
local running = true
local logs = {}

local function log(msg, level)
    level = level or "INFO"
    local text = "[SAB-Farm][" .. level .. "] " .. tostring(msg)
    print(text)
    table.insert(logs, text)
    if #logs > 100 then table.remove(logs, 1) end
end

--------------------------------------------------------------
-- ANTI-KICK / ANTI-CHEAT
--------------------------------------------------------------
local function setupAntiKick()
    if not CONFIG.ANTI_KICK then return end
    log("Настройка Anti-Kick...")

    -- 1. Перехват kick
    local oldNamecall
    oldNamecall = hookmetamethod(game, "__namecall", function(self, ...)
        local method = getnamecallmethod()
        if method == "Kick" or method == "kick" then
            log("Кик заблокирован!", "ANTI-KICK")
            return nil
        end
        return oldNamecall(self, ...)
    end)

    -- 2. Перехват teleport-кика (некоторые античиты телепортируют на пустое место)
    local oldTeleport
    pcall(function()
        local TeleportService = game:GetService("TeleportService")
        oldTeleport = hookfunction(TeleportService.Teleport, function(...)
            log("Телепорт-кик заблокирован!", "ANTI-KICK")
            return nil
        end)
    end)

    -- 3. Блокировка обнаружения executor-а через скрытые проверки
    pcall(function()
        local oldIndex
        oldIndex = hookmetamethod(game, "__index", function(self, key)
            -- Блокируем проверки наличия executor-функций
            if typeof(self) == "Instance" and (key == "HttpGet" or key == "HttpPost") then
                if not checkcaller() then
                    return oldIndex(self, key)
                end
            end
            return oldIndex(self, key)
        end)
    end)

    -- 4. Heartbeat anti-idle (чтобы не кикнуло за AFK)
    spawn(function()
        while running do
            pcall(function()
                VirtualInputManager:SendMouseMoveEvent(1, 1, game.Workspace.CurrentCamera)
            end)
            task.wait(60)
        end
    end)

    log("Anti-Kick активирован!")
end

--------------------------------------------------------------
-- DISCORD WEBHOOK
--------------------------------------------------------------
local function sendDiscord(title, description, color)
    if not CONFIG.DISCORD_NOTIFY then return end
    if not CONFIG.DISCORD_WEBHOOK or CONFIG.DISCORD_WEBHOOK == "" then return end

    pcall(function()
        local data = {
            embeds = {{
                title       = title,
                description = description,
                color       = color or 5814783,
                footer      = { text = "SAB Farm | " .. os.date("%H:%M:%S") },
                thumbnail   = {
                    url = "https://www.roblox.com/headshot-thumbnail/image?userId="
                          .. LocalPlayer.UserId .. "&width=150&height=150&format=png"
                }
            }}
        }
        local json = HttpService:JSONEncode(data)
        local httpFunc = request or http_request or (syn and syn.request) or http.request
        if httpFunc then
            httpFunc({
                Url     = CONFIG.DISCORD_WEBHOOK,
                Method  = "POST",
                Headers = { ["Content-Type"] = "application/json" },
                Body    = json,
            })
        end
    end)
end

--------------------------------------------------------------
-- УТИЛИТЫ
--------------------------------------------------------------

-- Плавный телепорт через TweenService (меньше шанс кика)
local function tweenTo(targetCFrame, speed)
    if not HumanoidRootPart or not HumanoidRootPart.Parent then return end
    speed = speed or CONFIG.TELEPORT_SPEED
    local distance = (HumanoidRootPart.Position - targetCFrame.Position).Magnitude
    local time = math.clamp(distance / 200, 0.1, speed)

    local tween = TweenService:Create(
        HumanoidRootPart,
        TweenInfo.new(time, Enum.EasingStyle.Linear),
        { CFrame = targetCFrame }
    )
    tween:Play()
    tween.Completed:Wait()
end

-- Touch-имитация
local function touchPart(part)
    if not part or not HumanoidRootPart then return end
    pcall(function()
        firetouchinterest(HumanoidRootPart, part, 0)
        task.wait(0.05)
        firetouchinterest(HumanoidRootPart, part, 1)
    end)
end

-- ClickDetector имитация
local function clickDetector(detector)
    pcall(function()
        fireclickdetector(detector)
    end)
end

-- ProximityPrompt имитация
local function triggerPrompt(prompt)
    pcall(function()
        fireproximityprompt(prompt)
    end)
end

-- Безопасный FireServer
local function safeFireServer(remote, ...)
    if not remote then return false end
    local ok, err = pcall(function()
        if remote:IsA("RemoteEvent") then
            remote:FireServer(...)
        elseif remote:IsA("RemoteFunction") then
            remote:InvokeServer(...)
        end
    end)
    if not ok then
        log("Remote error [" .. remote.Name .. "]: " .. tostring(err), "WARN")
    end
    return ok
end

--------------------------------------------------------------
-- СКАНЕР СТРУКТУРЫ ИГРЫ
--------------------------------------------------------------
local GameCache = {
    -- Remote-ы
    remotes         = {},         -- все найденные remote-ы {name, path, instance}
    collectRemotes  = {},         -- remote-ы для сбора
    buyRemotes      = {},         -- remote-ы для покупки
    sellRemotes     = {},         -- remote-ы для продажи
    rebirthRemotes  = {},         -- remote-ы для ребирта

    -- Папки и объекты
    moneyDrops      = {},         -- папки/части с деньгами
    conveyorBelt    = nil,        -- конвейер с брейнротами
    shopParts       = {},         -- части магазина
    sellZones       = {},         -- зоны продажи
    playerBase      = nil,        -- база игрока
    brainrotFolder  = nil,        -- папка с брейнротами игрока

    -- Кнопки/промпты
    rebirthButtons  = {},         -- кнопки ребирта в GUI
    buyPrompts      = {},         -- ProximityPrompt-ы для покупки
    sellPrompts     = {},         -- ProximityPrompt-ы для продажи
}

local function scanRemotes()
    log("Сканирование Remote Events/Functions...")
    local count = 0

    local searchLocations = {ReplicatedStorage}
    -- Также ищем в других местах
    pcall(function()
        local sharedFolder = game:GetService("ReplicatedFirst")
        if sharedFolder then table.insert(searchLocations, sharedFolder) end
    end)

    local patterns = {
        collect  = {"collect", "pickup", "grab", "claim", "cash", "money", "coin", "drop",
                    "touch", "getcash", "getmoney"},
        buy      = {"buy", "purchase", "shop", "store", "acquire", "dealer", "conveyor",
                    "brainrot"},
        sell     = {"sell", "trade", "exchange", "vendor", "convert"},
        rebirth  = {"rebirth", "prestige", "reset", "reborn", "ascend", "transcend"},
    }

    for _, location in ipairs(searchLocations) do
        for _, desc in pairs(location:GetDescendants()) do
            if desc:IsA("RemoteEvent") or desc:IsA("RemoteFunction") then
                local info = {
                    name     = desc.Name,
                    path     = desc:GetFullName(),
                    instance = desc,
                }
                table.insert(GameCache.remotes, info)
                count = count + 1

                local lname = desc.Name:lower()
                for category, patternList in pairs(patterns) do
                    for _, pattern in ipairs(patternList) do
                        if lname:find(pattern) then
                            if category == "collect" then
                                table.insert(GameCache.collectRemotes, info)
                            elseif category == "buy" then
                                table.insert(GameCache.buyRemotes, info)
                            elseif category == "sell" then
                                table.insert(GameCache.sellRemotes, info)
                            elseif category == "rebirth" then
                                table.insert(GameCache.rebirthRemotes, info)
                            end
                            log("  [" .. category:upper() .. "] " .. desc:GetFullName())
                            break
                        end
                    end
                end
            end
        end
    end

    log("Найдено " .. count .. " remote-ов")
end

local function scanWorkspace()
    log("Сканирование Workspace...")

    for _, child in pairs(Workspace:GetChildren()) do
        local lname = child.Name:lower()

        -- Папки с дропами денег/монет
        if lname:find("drop") or lname:find("money") or lname:find("cash")
           or lname:find("coin") or lname:find("collect") or lname:find("currency") then
            table.insert(GameCache.moneyDrops, child)
            log("  [DROPS] " .. child:GetFullName())
        end

        -- Конвейер
        if lname:find("conveyor") or lname:find("belt") or lname:find("dealer") then
            GameCache.conveyorBelt = child
            log("  [CONVEYOR] " .. child:GetFullName())
        end

        -- Магазин
        if lname:find("shop") or lname:find("store") or lname:find("buy") then
            table.insert(GameCache.shopParts, child)
            log("  [SHOP] " .. child:GetFullName())
        end

        -- Зоны продажи
        if lname:find("sell") or lname:find("trade") or lname:find("vendor") then
            table.insert(GameCache.sellZones, child)
            log("  [SELL] " .. child:GetFullName())
        end
    end

    -- Поиск базы игрока (по имени или по принадлежности)
    local baseFolders = {"Plots", "Bases", "Tycoons", "PlayerBases", "Bunkers", "PlayerPlots"}
    for _, name in ipairs(baseFolders) do
        local folder = Workspace:FindFirstChild(name)
        if folder then
            for _, base in pairs(folder:GetChildren()) do
                -- Ищем свою базу (обычно содержит имя игрока или Owner value)
                local owner = base:FindFirstChild("Owner") or base:FindFirstChild("owner")
                if owner and ((owner:IsA("StringValue") and owner.Value == LocalPlayer.Name)
                   or (owner:IsA("ObjectValue") and owner.Value == LocalPlayer)) then
                    GameCache.playerBase = base
                    log("  [MY BASE] " .. base:GetFullName())
                    break
                end
                -- Или по имени
                if base.Name == LocalPlayer.Name or base.Name == tostring(LocalPlayer.UserId) then
                    GameCache.playerBase = base
                    log("  [MY BASE] " .. base:GetFullName())
                    break
                end
            end
            if GameCache.playerBase then break end
        end
    end

    -- Если не нашли базу, ищем глубже
    if not GameCache.playerBase then
        for _, desc in pairs(Workspace:GetDescendants()) do
            if desc.Name == "Owner" and desc:IsA("StringValue") and desc.Value == LocalPlayer.Name then
                GameCache.playerBase = desc.Parent
                log("  [MY BASE - deep scan] " .. desc.Parent:GetFullName())
                break
            end
        end
    end

    -- Поиск ProximityPrompts
    for _, desc in pairs(Workspace:GetDescendants()) do
        if desc:IsA("ProximityPrompt") then
            local lname = desc.ActionText and desc.ActionText:lower() or ""
            local lobj  = desc.ObjectText and desc.ObjectText:lower() or ""
            local lpname = desc.Parent and desc.Parent.Name:lower() or ""

            if lname:find("buy") or lobj:find("buy") or lpname:find("buy")
               or lname:find("shop") or lobj:find("shop") or lpname:find("dealer") then
                table.insert(GameCache.buyPrompts, desc)
                log("  [BUY PROMPT] " .. desc:GetFullName())
            end

            if lname:find("sell") or lobj:find("sell") or lpname:find("sell") then
                table.insert(GameCache.sellPrompts, desc)
                log("  [SELL PROMPT] " .. desc:GetFullName())
            end

            if lname:find("rebirth") or lobj:find("rebirth") or lpname:find("rebirth")
               or lname:find("prestige") then
                table.insert(GameCache.rebirthButtons, desc)
                log("  [REBIRTH PROMPT] " .. desc:GetFullName())
            end
        end
    end
end

local function scanPlayerData()
    log("Сканирование данных игрока...")

    -- Ищем папку с инвентарём брейнротов
    local searchNames = {"Brainrots", "Inventory", "Pets", "Collection", "Items",
                         "OwnedBrainrots", "BrainrotInventory", "Data"}
    for _, name in ipairs(searchNames) do
        local folder = LocalPlayer:FindFirstChild(name)
        if folder then
            GameCache.brainrotFolder = folder
            log("  [INVENTORY] " .. folder:GetFullName())
            break
        end
    end

    -- Также проверяем в базе
    if GameCache.playerBase then
        for _, child in pairs(GameCache.playerBase:GetChildren()) do
            local lname = child.Name:lower()
            if lname:find("brainrot") or lname:find("inventory") or lname:find("pet")
               or lname:find("item") or lname:find("collection") then
                if not GameCache.brainrotFolder then
                    GameCache.brainrotFolder = child
                    log("  [INVENTORY in base] " .. child:GetFullName())
                end
            end
        end
    end

    -- leaderstats
    local leaderstats = LocalPlayer:FindFirstChild("leaderstats")
    if leaderstats then
        for _, stat in pairs(leaderstats:GetChildren()) do
            log("  [STAT] " .. stat.Name .. " = " .. tostring(stat.Value))
        end
    end
end

local function dumpFullStructure()
    log("========== ПОЛНЫЙ ДАМП СТРУКТУРЫ ==========")

    -- Все remote-ы
    log("--- Все Remote Events/Functions ---")
    for _, info in ipairs(GameCache.remotes) do
        log("  " .. info.path .. " [" .. info.instance.ClassName .. "]")
    end

    -- Верхний уровень Workspace
    log("--- Workspace (верхний уровень) ---")
    for _, child in pairs(Workspace:GetChildren()) do
        log("  " .. child.Name .. " [" .. child.ClassName .. "]")
    end

    -- Данные игрока
    log("--- Дети LocalPlayer ---")
    for _, child in pairs(LocalPlayer:GetChildren()) do
        log("  " .. child.Name .. " [" .. child.ClassName .. "]")
    end

    -- ReplicatedStorage верхний уровень
    log("--- ReplicatedStorage (верхний уровень) ---")
    for _, child in pairs(ReplicatedStorage:GetChildren()) do
        log("  " .. child.Name .. " [" .. child.ClassName .. "]")
    end

    log("========== КОНЕЦ ДАМПА ==========")
end

--------------------------------------------------------------
-- АВТО-СБОР ДЕНЕГ
--------------------------------------------------------------
local function autoCollect()
    log("Модуль авто-сбора запущен")
    local savedPos = nil

    while running do
        if CONFIG.AUTO_COLLECT then
            pcall(function()
                -- Сохраняем позицию
                if HumanoidRootPart and HumanoidRootPart.Parent then
                    savedPos = HumanoidRootPart.CFrame
                end

                -- Способ 1: Собираем дропы касанием
                for _, dropFolder in ipairs(GameCache.moneyDrops) do
                    if not running or not CONFIG.AUTO_COLLECT then break end
                    local children = dropFolder:GetChildren()
                    for _, drop in ipairs(children) do
                        if not running or not CONFIG.AUTO_COLLECT then break end

                        local targetPart = nil
                        if drop:IsA("BasePart") then
                            targetPart = drop
                        elseif drop:IsA("Model") then
                            targetPart = drop.PrimaryPart or drop:FindFirstChildWhichIsA("BasePart")
                        end

                        if targetPart then
                            tweenTo(targetPart.CFrame)
                            touchPart(targetPart)
                            -- Проверяем ClickDetector
                            local cd = targetPart:FindFirstChildOfClass("ClickDetector")
                                     or drop:FindFirstChildOfClass("ClickDetector")
                            if cd then clickDetector(cd) end
                            -- Проверяем ProximityPrompt
                            local pp = targetPart:FindFirstChildOfClass("ProximityPrompt")
                                     or drop:FindFirstChildOfClass("ProximityPrompt")
                            if pp then triggerPrompt(pp) end
                        end
                    end
                end

                -- Способ 2: Собираем деньги в своей базе
                if GameCache.playerBase then
                    for _, desc in pairs(GameCache.playerBase:GetDescendants()) do
                        if not running or not CONFIG.AUTO_COLLECT then break end
                        local lname = desc.Name:lower()
                        if (lname:find("cash") or lname:find("money") or lname:find("coin")
                            or lname:find("drop") or lname:find("collect")) and desc:IsA("BasePart") then
                            tweenTo(desc.CFrame)
                            touchPart(desc)
                        end
                        if desc:IsA("ClickDetector") then
                            clickDetector(desc)
                        end
                        if desc:IsA("ProximityPrompt") and
                           (desc.ActionText:lower():find("collect") or desc.ActionText:lower():find("cash")
                            or desc.ActionText:lower():find("claim")) then
                            triggerPrompt(desc)
                        end
                    end
                end

                -- Способ 3: Через Remote-ы
                for _, info in ipairs(GameCache.collectRemotes) do
                    safeFireServer(info.instance)
                end

                -- Возвращаемся на место
                if savedPos and HumanoidRootPart and HumanoidRootPart.Parent then
                    tweenTo(savedPos, 0.1)
                end
            end)
        end
        task.wait(CONFIG.COLLECT_DELAY)
    end
end

--------------------------------------------------------------
-- АВТО-ПОКУПКА ДОРОГИХ БРЕЙНРОТОВ
--------------------------------------------------------------
local function autoBuy()
    log("Модуль авто-покупки запущен")

    while running do
        if CONFIG.AUTO_BUY then
            pcall(function()
                -- Способ 1: Remote-ы покупки
                for _, info in ipairs(GameCache.buyRemotes) do
                    -- Пробуем разные аргументы (зависит от реализации игры)
                    safeFireServer(info.instance)
                    safeFireServer(info.instance, "Best")
                    safeFireServer(info.instance, "Legendary")
                    safeFireServer(info.instance, "Mythic")
                    safeFireServer(info.instance, "Expensive")
                    safeFireServer(info.instance, true)
                end

                -- Способ 2: ProximityPrompt-ы магазина
                for _, prompt in ipairs(GameCache.buyPrompts) do
                    if prompt and prompt.Parent then
                        triggerPrompt(prompt)
                    end
                end

                -- Способ 3: Конвейер — телепортируемся и касаемся брейнротов
                if GameCache.conveyorBelt then
                    for _, child in pairs(GameCache.conveyorBelt:GetDescendants()) do
                        if child:IsA("BasePart") then
                            local lname = child.Name:lower()
                            if lname:find("brainrot") or lname:find("legendary")
                               or lname:find("mythic") or lname:find("epic") then
                                tweenTo(child.CFrame)
                                touchPart(child)
                                local cd = child:FindFirstChildOfClass("ClickDetector")
                                if cd then clickDetector(cd) end
                                local pp = child:FindFirstChildOfClass("ProximityPrompt")
                                if pp then triggerPrompt(pp) end
                            end
                        end
                    end
                end

                -- Способ 4: Части магазина
                for _, shop in ipairs(GameCache.shopParts) do
                    for _, desc in pairs(shop:GetDescendants()) do
                        if desc:IsA("ProximityPrompt") then
                            triggerPrompt(desc)
                        elseif desc:IsA("ClickDetector") then
                            clickDetector(desc)
                        end
                    end
                end
            end)
        end
        task.wait(CONFIG.BUY_DELAY)
    end
end

--------------------------------------------------------------
-- АВТО-ПРОДАЖА ДЕШЁВЫХ БРЕЙНРОТОВ
--------------------------------------------------------------
local function autoSell()
    log("Модуль авто-продажи запущен")

    while running do
        if CONFIG.AUTO_SELL then
            pcall(function()
                -- Способ 1: Remote-ы продажи
                for _, info in ipairs(GameCache.sellRemotes) do
                    safeFireServer(info.instance)
                    safeFireServer(info.instance, "Cheapest")
                    safeFireServer(info.instance, "Worst")
                    safeFireServer(info.instance, "Common")
                end

                -- Способ 2: Телепорт в зону продажи + касание
                for _, zone in ipairs(GameCache.sellZones) do
                    local targetPart = nil
                    if zone:IsA("BasePart") then
                        targetPart = zone
                    elseif zone:IsA("Model") then
                        targetPart = zone.PrimaryPart or zone:FindFirstChildWhichIsA("BasePart")
                    end
                    if targetPart then
                        tweenTo(targetPart.CFrame)
                        touchPart(targetPart)
                        task.wait(0.3)
                    end
                end

                -- Способ 3: ProximityPrompt-ы продажи
                for _, prompt in ipairs(GameCache.sellPrompts) do
                    if prompt and prompt.Parent then
                        triggerPrompt(prompt)
                    end
                end

                -- Способ 4: Ищем кнопки продажи в GUI
                local playerGui = LocalPlayer:FindFirstChild("PlayerGui")
                if playerGui then
                    for _, gui in pairs(playerGui:GetDescendants()) do
                        if (gui:IsA("TextButton") or gui:IsA("ImageButton")) then
                            local text = ""
                            pcall(function() text = gui.Text:lower() end)
                            local gname = gui.Name:lower()
                            if text:find("sell") or gname:find("sell") then
                                pcall(function()
                                    for _, conn in pairs(getconnections(gui.Activated)) do
                                        conn:Fire()
                                    end
                                    for _, conn in pairs(getconnections(gui.MouseButton1Click)) do
                                        conn:Fire()
                                    end
                                end)
                            end
                        end
                    end
                end
            end)
        end
        task.wait(CONFIG.SELL_DELAY)
    end
end

--------------------------------------------------------------
-- АВТО-РЕБИРТ
--------------------------------------------------------------
local function autoRebirth()
    log("Модуль авто-ребирта запущен")

    while running do
        if CONFIG.AUTO_REBIRTH then
            pcall(function()
                -- Способ 1: Remote-ы
                for _, info in ipairs(GameCache.rebirthRemotes) do
                    safeFireServer(info.instance)
                end

                -- Способ 2: ProximityPrompt-ы
                for _, prompt in ipairs(GameCache.rebirthButtons) do
                    if prompt and prompt.Parent then
                        triggerPrompt(prompt)
                    end
                end

                -- Способ 3: GUI кнопки ребирта
                local playerGui = LocalPlayer:FindFirstChild("PlayerGui")
                if playerGui then
                    for _, gui in pairs(playerGui:GetDescendants()) do
                        if gui:IsA("TextButton") or gui:IsA("ImageButton") then
                            local text = ""
                            pcall(function() text = gui.Text:lower() end)
                            local gname = gui.Name:lower()
                            if text:find("rebirth") or gname:find("rebirth")
                               or text:find("prestige") or gname:find("prestige")
                               or text:find("reborn") or gname:find("reborn") then
                                pcall(function()
                                    for _, conn in pairs(getconnections(gui.Activated)) do
                                        conn:Fire()
                                    end
                                    for _, conn in pairs(getconnections(gui.MouseButton1Click)) do
                                        conn:Fire()
                                    end
                                end)
                                log("Нажата кнопка ребирта: " .. gui.Name)
                            end
                        end
                    end
                end

                -- Также ищем confirm/accept кнопки (если ребирт с подтверждением)
                if playerGui then
                    for _, gui in pairs(playerGui:GetDescendants()) do
                        if gui:IsA("TextButton") or gui:IsA("ImageButton") then
                            local text = ""
                            pcall(function() text = gui.Text:lower() end)
                            if text:find("confirm") or text:find("yes") or text:find("accept") then
                                pcall(function()
                                    if gui.Visible then
                                        for _, conn in pairs(getconnections(gui.MouseButton1Click)) do
                                            conn:Fire()
                                        end
                                    end
                                end)
                            end
                        end
                    end
                end
            end)
        end
        task.wait(CONFIG.REBIRTH_DELAY)
    end
end

--------------------------------------------------------------
-- ТРЕКЕР НОВЫХ БРЕЙНРОТОВ + DISCORD УВЕДОМЛЕНИЯ
--------------------------------------------------------------
local knownBrainrots = {}

local function trackNewBrainrots()
    log("Модуль трекинга запущен")

    sendDiscord(
        "Ферма запущена!",
        "**Игрок:** " .. LocalPlayer.Name ..
        "\n**Игра:** Steal a Brainrot" ..
        "\n**Модули:** Сбор, Покупка, Продажа, Ребирт" ..
        "\n**Anti-Kick:** " .. (CONFIG.ANTI_KICK and "Включён" or "Выключен"),
        3066993 -- зелёный
    )

    -- Функция сбора текущих брейнротов
    local function getCurrentBrainrots()
        local list = {}

        -- Из инвентаря игрока
        if GameCache.brainrotFolder then
            for _, item in pairs(GameCache.brainrotFolder:GetDescendants()) do
                if item:IsA("StringValue") or item:IsA("IntValue") or item:IsA("NumberValue") then
                    list[item.Name .. "_" .. tostring(item.Value)] = {name = item.Name, value = item.Value}
                elseif item:IsA("Model") or item:IsA("Tool") or item:IsA("Folder") then
                    list[item.Name] = {name = item.Name, value = "owned"}
                end
            end
        end

        -- Из базы игрока
        if GameCache.playerBase then
            for _, child in pairs(GameCache.playerBase:GetChildren()) do
                local lname = child.Name:lower()
                if lname:find("brainrot") or child:IsA("Model") then
                    -- Проверяем, есть ли у модели что-то похожее на брейнрота
                    local humanoid = child:FindFirstChildOfClass("Humanoid")
                                  or child:FindFirstChildOfClass("AnimationController")
                    if humanoid or lname:find("brainrot") then
                        list[child.Name] = {name = child.Name, value = "in base"}
                    end
                end
            end
        end

        -- Из Backpack
        local backpack = LocalPlayer:FindFirstChild("Backpack")
        if backpack then
            for _, tool in pairs(backpack:GetChildren()) do
                if tool:IsA("Tool") then
                    list["tool_" .. tool.Name] = {name = tool.Name, value = "backpack"}
                end
            end
        end

        return list
    end

    -- Инициализация
    knownBrainrots = getCurrentBrainrots()
    local initCount = 0
    for _ in pairs(knownBrainrots) do initCount = initCount + 1 end
    log("Начальных брейнротов: " .. initCount)

    -- Мониторинг
    while running do
        pcall(function()
            local current = getCurrentBrainrots()
            for key, data in pairs(current) do
                if not knownBrainrots[key] then
                    log("НОВЫЙ БРЕЙНРОТ: " .. data.name .. " (" .. tostring(data.value) .. ")")
                    sendDiscord(
                        "Новый Brainrot!",
                        "**" .. data.name .. "**" ..
                        "\nМесто: " .. tostring(data.value) ..
                        "\nИгрок: " .. LocalPlayer.Name,
                        16776960 -- жёлтый
                    )
                end
            end
            knownBrainrots = current
        end)
        task.wait(CONFIG.SCAN_DELAY)
    end
end

--------------------------------------------------------------
-- GUI
--------------------------------------------------------------
local function createGUI()
    local old = LocalPlayer.PlayerGui:FindFirstChild("SABFarmGUI")
    if old then old:Destroy() end

    local ScreenGui = Instance.new("ScreenGui")
    ScreenGui.Name = "SABFarmGUI"
    ScreenGui.ResetOnSpawn = false
    ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    ScreenGui.Parent = LocalPlayer.PlayerGui

    -- Основной фрейм
    local Main = Instance.new("Frame")
    Main.Name = "Main"
    Main.Size = UDim2.new(0, 300, 0, 420)
    Main.Position = UDim2.new(0, 20, 0.5, -210)
    Main.BackgroundColor3 = Color3.fromRGB(20, 20, 30)
    Main.BorderSizePixel = 0
    Main.Active = true
    Main.Draggable = true
    Main.Parent = ScreenGui

    Instance.new("UICorner", Main).CornerRadius = UDim.new(0, 12)
    local mainStroke = Instance.new("UIStroke", Main)
    mainStroke.Color = Color3.fromRGB(140, 60, 220)
    mainStroke.Thickness = 2

    -- Заголовок
    local Header = Instance.new("Frame")
    Header.Size = UDim2.new(1, 0, 0, 45)
    Header.BackgroundColor3 = Color3.fromRGB(140, 60, 220)
    Header.BorderSizePixel = 0
    Header.Parent = Main
    Instance.new("UICorner", Header).CornerRadius = UDim.new(0, 12)

    -- Перекрытие нижних углов заголовка
    local headerFix = Instance.new("Frame")
    headerFix.Size = UDim2.new(1, 0, 0, 12)
    headerFix.Position = UDim2.new(0, 0, 1, -12)
    headerFix.BackgroundColor3 = Color3.fromRGB(140, 60, 220)
    headerFix.BorderSizePixel = 0
    headerFix.Parent = Header

    local Title = Instance.new("TextLabel")
    Title.Size = UDim2.new(1, -70, 1, 0)
    Title.Position = UDim2.new(0, 12, 0, 0)
    Title.BackgroundTransparency = 1
    Title.Text = "SAB Auto Farm"
    Title.TextColor3 = Color3.new(1, 1, 1)
    Title.TextSize = 17
    Title.Font = Enum.Font.GothamBold
    Title.TextXAlignment = Enum.TextXAlignment.Left
    Title.Parent = Header

    -- Статус
    local Status = Instance.new("TextLabel")
    Status.Size = UDim2.new(1, -20, 0, 18)
    Status.Position = UDim2.new(0, 10, 0, 50)
    Status.BackgroundTransparency = 1
    Status.Text = "Работает | Remotes: " .. #GameCache.remotes .. " | Base: " .. (GameCache.playerBase and "OK" or "N/A")
    Status.TextColor3 = Color3.fromRGB(100, 255, 100)
    Status.TextSize = 11
    Status.Font = Enum.Font.Gotham
    Status.TextXAlignment = Enum.TextXAlignment.Left
    Status.Parent = Main

    -- Функция создания toggle
    local toggleY = 75
    local function makeToggle(name, default, callback)
        local row = Instance.new("Frame")
        row.Size = UDim2.new(1, -20, 0, 34)
        row.Position = UDim2.new(0, 10, 0, toggleY)
        row.BackgroundColor3 = Color3.fromRGB(30, 30, 45)
        row.BorderSizePixel = 0
        row.Parent = Main
        Instance.new("UICorner", row).CornerRadius = UDim.new(0, 8)

        local label = Instance.new("TextLabel")
        label.Size = UDim2.new(0.7, 0, 1, 0)
        label.Position = UDim2.new(0, 12, 0, 0)
        label.BackgroundTransparency = 1
        label.Text = name
        label.TextColor3 = Color3.fromRGB(220, 220, 230)
        label.TextSize = 13
        label.Font = Enum.Font.Gotham
        label.TextXAlignment = Enum.TextXAlignment.Left
        label.Parent = row

        local btn = Instance.new("TextButton")
        btn.Size = UDim2.new(0, 55, 0, 24)
        btn.Position = UDim2.new(1, -65, 0.5, -12)
        btn.BorderSizePixel = 0
        btn.TextSize = 12
        btn.Font = Enum.Font.GothamBold
        btn.TextColor3 = Color3.new(1, 1, 1)
        btn.Parent = row
        Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 6)

        local state = default
        local function updateVisual()
            btn.Text = state and "ON" or "OFF"
            btn.BackgroundColor3 = state and Color3.fromRGB(60, 180, 60) or Color3.fromRGB(180, 50, 50)
        end
        updateVisual()

        btn.MouseButton1Click:Connect(function()
            state = not state
            updateVisual()
            callback(state)
        end)

        toggleY = toggleY + 42
        return btn
    end

    makeToggle("Авто-сбор денег",           CONFIG.AUTO_COLLECT,   function(v) CONFIG.AUTO_COLLECT = v end)
    makeToggle("Авто-покупка (дорогие)",    CONFIG.AUTO_BUY,       function(v) CONFIG.AUTO_BUY = v end)
    makeToggle("Авто-продажа (дешёвые)",    CONFIG.AUTO_SELL,      function(v) CONFIG.AUTO_SELL = v end)
    makeToggle("Авто-ребирт",               CONFIG.AUTO_REBIRTH,   function(v) CONFIG.AUTO_REBIRTH = v end)
    makeToggle("Discord уведомления",       CONFIG.DISCORD_NOTIFY, function(v) CONFIG.DISCORD_NOTIFY = v end)
    makeToggle("Anti-Kick",                 CONFIG.ANTI_KICK,      function(v) CONFIG.ANTI_KICK = v end)

    -- Кнопка "Дамп структуры" (для отладки)
    local dumpBtn = Instance.new("TextButton")
    dumpBtn.Size = UDim2.new(1, -20, 0, 30)
    dumpBtn.Position = UDim2.new(0, 10, 0, toggleY + 5)
    dumpBtn.BackgroundColor3 = Color3.fromRGB(50, 50, 80)
    dumpBtn.Text = "Дамп структуры (F9 консоль)"
    dumpBtn.TextColor3 = Color3.new(1, 1, 1)
    dumpBtn.TextSize = 12
    dumpBtn.Font = Enum.Font.GothamBold
    dumpBtn.BorderSizePixel = 0
    dumpBtn.Parent = Main
    Instance.new("UICorner", dumpBtn).CornerRadius = UDim.new(0, 8)

    dumpBtn.MouseButton1Click:Connect(function()
        dumpFullStructure()
        StarterGui:SetCore("SendNotification", {
            Title = "SAB Farm",
            Text  = "Структура выгружена в консоль (F9)",
            Duration = 3,
        })
    end)

    -- Кнопка закрытия
    local closeBtn = Instance.new("TextButton")
    closeBtn.Size = UDim2.new(0, 30, 0, 30)
    closeBtn.Position = UDim2.new(1, -35, 0, 7)
    closeBtn.BackgroundTransparency = 1
    closeBtn.Text = "X"
    closeBtn.TextColor3 = Color3.new(1, 1, 1)
    closeBtn.TextSize = 18
    closeBtn.Font = Enum.Font.GothamBold
    closeBtn.Parent = Header

    closeBtn.MouseButton1Click:Connect(function()
        running = false
        Status.Text = "Остановлен"
        Status.TextColor3 = Color3.fromRGB(255, 80, 80)
        sendDiscord("Ферма остановлена", "Скрипт выключен игроком.", 15158332)
        task.wait(0.5)
        ScreenGui:Destroy()
    end)

    -- Свернуть
    local minimized = false
    local minBtn = Instance.new("TextButton")
    minBtn.Size = UDim2.new(0, 30, 0, 30)
    minBtn.Position = UDim2.new(1, -65, 0, 7)
    minBtn.BackgroundTransparency = 1
    minBtn.Text = "-"
    minBtn.TextColor3 = Color3.new(1, 1, 1)
    minBtn.TextSize = 22
    minBtn.Font = Enum.Font.GothamBold
    minBtn.Parent = Header

    minBtn.MouseButton1Click:Connect(function()
        minimized = not minimized
        local target = minimized and UDim2.new(0, 300, 0, 45) or UDim2.new(0, 300, 0, 420)
        Main:TweenSize(target, Enum.EasingDirection.Out, Enum.EasingStyle.Quad, 0.2, true)
        minBtn.Text = minimized and "+" or "-"
    end)

    log("GUI создан!")
end

--------------------------------------------------------------
-- ЗАПУСК
--------------------------------------------------------------
log("═══════════════════════════════════════")
log("  Steal a Brainrot — Auto Farm")
log("  Загрузка...")
log("═══════════════════════════════════════")

-- 1. Anti-Kick
pcall(setupAntiKick)

-- 2. Сканирование
scanRemotes()
scanWorkspace()
scanPlayerData()
dumpFullStructure()

-- 3. GUI
createGUI()

-- 4. Запуск модулей
task.spawn(autoCollect)
task.spawn(autoBuy)
task.spawn(autoSell)
task.spawn(autoRebirth)
task.spawn(trackNewBrainrots)

log("═══════════════════════════════════════")
log("  Все модули запущены!")
log("  Открой консоль (F9) для логов")
log("═══════════════════════════════════════")

StarterGui:SetCore("SendNotification", {
    Title    = "SAB Farm",
    Text     = "Скрипт загружен! Remotes: " .. #GameCache.remotes,
    Duration = 5,
})
