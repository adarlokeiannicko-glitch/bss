-- BSS Lite v0.3.1 (fixed). Paths marked [UNVERIFIED] are still from memory.
local function say(...) print("[bss]", ...) end
pcall(function()
  game:GetService("StarterGui"):SetCore("SendNotification", { Title = "BSS", Text = "script started", Duration = 5 })
end)
say("1/5 started")

local ok, err = pcall(function()
  if getgenv().BSS_KILL then pcall(getgenv().BSS_KILL) end
  local Players = game:GetService("Players")
  local RS = game:GetService("ReplicatedStorage")
  local UIS = game:GetService("UserInputService")
  local lp = Players.LocalPlayer
  local alive = true
  local state = "idle"
  local CFG = { autofarm = false, dig = true, tokens = true, convert = true,
    field = "Sunflower Field", convertPct = 95, tokenRadius = 45 }

  local function find(root, path)
    local o = root
    for seg in path:gmatch("[^%.]+") do
      o = o and o:FindFirstChild(seg)
      if not o then return nil end
    end
    return o
  end
  local R = {}
  local function resolve()
    R.toolCollect  = find(RS, "Events.ToolCollect")
    R.hiveCmd      = find(RS, "Events.PlayerHiveCommand")
    R.pollen       = find(lp, "CoreStats.Pollen")
    R.capacity     = find(lp, "CoreStats.Capacity")
    R.zones        = find(workspace, "FlowerZones")
    R.hives        = find(workspace, "Honeycombs")
    R.collectibles = find(workspace, "Collectibles")
  end
  resolve()
  say("2/5 paths resolved")
  for k, v in pairs(R) do say("  ", k, v and "OK" or "MISSING") end

  -- FIX #1: ToolCollect only works with a tool equipped. Equip one first.
  local function equipTool()
    local c = lp.Character
    if not c then return nil end
    -- Already equipped?
    for _, t in ipairs(c:GetChildren()) do
      if t:IsA("Tool") and t:FindFirstChild("Handle") then return t end
    end
    local bp = lp:FindFirstChildOfClass("Backpack")
    if not bp then return nil end
    for _, t in ipairs(bp:GetChildren()) do
      if t:IsA("Tool") and t:FindFirstChild("Handle") then
        local hum = c:FindFirstChildOfClass("Humanoid")
        if hum then
          pcall(function() hum:EquipTool(t) end)
        else
          t.Parent = c
        end
        task.wait(0.1)
        return t
      end
    end
    return nil
  end

  local function parts()
    local c = lp.Character
    if not c then return end
    local h, hum = c:FindFirstChild("HumanoidRootPart"), c:FindFirstChildOfClass("Humanoid")
    if h and hum then return h, hum end
  end
  local function stopped() return not (alive and CFG.autofarm) end
  local function walkTo(pos, timeout)
    local hrp, hum = parts()
    if not hrp then task.wait(1) return false end
    hum:MoveTo(pos)
    local t0 = os.clock()
    while os.clock() - t0 < (timeout or 12) and not stopped() do
      if (hrp.Position - pos).Magnitude < 6 then return true end
      task.wait(0.1)
    end
    return (hrp.Position - pos).Magnitude < 10
  end
  local function fire(remote, ...)
    local args = table.pack(...)
    return pcall(function() remote:FireServer(table.unpack(args, 1, args.n)) end)
  end
  local function full()
    return R.pollen and R.capacity and R.capacity.Value > 0
      and R.pollen.Value >= R.capacity.Value * (CFG.convertPct / 100)
  end

  local function myHivePos()
    if not R.hives then return nil end
    for _, h in ipairs(R.hives:GetChildren()) do
      local owner = h:FindFirstChild("Owner")
      if owner then
        -- FIX #2: Owner.Value is a StringValue (name), not a Player reference.
        local v = owner.Value
        if v == lp or v == lp.Name or tostring(v) == lp.Name then
          return h:GetPivot().Position
        end
      end
    end
    return nil
  end

  local function fieldPos()
    local f = R.zones and R.zones:FindFirstChild(CFG.field)
    if not f then say("field not found:", CFG.field) return nil end
    return f:IsA("BasePart") and f.Position or f:GetPivot().Position
  end

  local useClick = false  -- FIX #3: fallback state

  local function farmStep()
    if not CFG.autofarm then state = "idle" task.wait(0.3) return end
    if not (R.zones and R.pollen) then resolve() end
    local fp = fieldPos()
    if not fp then state = "field missing" task.wait(2) return end
    state = "to field"
    walkTo(fp, 25)
    state = "farming"
    local lastRise, lastPollen = os.clock(), R.pollen and R.pollen.Value or 0
    local warnedNoTool = false
    useClick = false
    while not stopped() and not full() do
      local tool = equipTool()  -- FIX #1
      if CFG.dig then
        if tool then
          if useClick then
            local click = tool:FindFirstChild("ClickEvent")
            if click and click:IsA("RemoteEvent") then fire(click) end
          else
            if R.toolCollect then fire(R.toolCollect) end
          end
        elseif not warnedNoTool then
          say("WARN: no equippable tool found (backpack empty?)")
          warnedNoTool = true
        end
      end
      if CFG.tokens and R.collectibles then
        for _, p in ipairs(R.collectibles:GetChildren()) do
          if stopped() or full() then break end
          if p:IsA("BasePart") and (p.Position - fp).Magnitude <= CFG.tokenRadius then walkTo(p.Position, 4) end
        end
      end
      if R.pollen then
        if R.pollen.Value > lastPollen then lastRise = os.clock() end
        lastPollen = R.pollen.Value
        if os.clock() - lastRise > 6 then
          if not useClick then
            -- FIX #3: try ClickEvent before giving up
            if tool and tool:FindFirstChild("ClickEvent") then
              useClick = true
              say("Switching to ClickEvent fallback")
            else
              say("WARN: Pollen not rising -> wrong field / no tool / bad remote")
            end
          else
            say("WARN: Pollen still not rising with ClickEvent")
          end
          lastRise = os.clock()
        end
      end
      task.wait(0.15)
    end

    if not stopped() and CFG.convert and R.hiveCmd and R.pollen then
      local pos = myHivePos()
      if not pos then say("own hive not found; convert skipped") return end
      state = "converting"
      walkTo(pos, 20)
      local before = R.pollen.Value
      fire(R.hiveCmd, "ToggleHoneyMaking")
      task.wait(4)
      if R.pollen.Value >= before then say("WARN: Pollen did not drop after convert") end
      local t0 = os.clock()
      while R.pollen.Value > 0 and os.clock() - t0 < 120 and not stopped() do task.wait(1) end
    end
  end
  task.spawn(function()
    while alive do
      local okf, e = pcall(farmStep)
      if not okf then say("farm error:", e) task.wait(2) end
      task.wait(0.1)
    end
  end)

  -- UI (unchanged)
  say("3/5 building UI")
  local parent
  local okh, h = pcall(function() return gethui and gethui() end)
  if okh and h then parent = h end
  if not parent then
    local okc = pcall(function() return game:GetService("CoreGui").Name end)
    parent = okc and game:GetService("CoreGui") or lp:WaitForChild("PlayerGui")
  end
  local function mk(class, props, par)
    local i = Instance.new(class)
    for k, v in pairs(props) do i[k] = v end
    i.Parent = par
    return i
  end
  local gui = mk("ScreenGui", { Name = "BSSLite", ResetOnSpawn = false }, parent)
  local win = mk("Frame", { Size = UDim2.fromOffset(270, 292), Position = UDim2.fromOffset(40, 80),
    BackgroundColor3 = Color3.fromRGB(22, 22, 28), Active = true, Draggable = true }, gui)
  mk("UICorner", { CornerRadius = UDim.new(0, 8) }, win)
  mk("TextLabel", { Size = UDim2.new(1, -40, 0, 26), Position = UDim2.fromOffset(10, 4), BackgroundTransparency = 1,
    Text = "BSS Lite v0.3.1  (RightShift: hide)", TextXAlignment = Enum.TextXAlignment.Left,
    TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.GothamBold, TextSize = 13 }, win)
  local status = mk("TextLabel", { Size = UDim2.new(1, -20, 0, 56), Position = UDim2.fromOffset(10, 32),
    BackgroundColor3 = Color3.fromRGB(32, 32, 40), TextColor3 = Color3.fromRGB(220, 220, 228), Font = Enum.Font.Gotham,
    TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = "" }, win)
  mk("UICorner", { CornerRadius = UDim.new(0, 6) }, status)

  local function button(y, text, cb)
    local b = mk("TextButton", { Size = UDim2.new(1, -20, 0, 28), Position = UDim2.fromOffset(10, y),
      BackgroundColor3 = Color3.fromRGB(45, 45, 56), TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.GothamMedium,
      TextSize = 13, Text = text }, win)
    mk("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
    b.MouseButton1Click:Connect(function() cb(b) end)
    return b
  end
  local function toggle(y, label, key)
    local function paint(b)
      b.Text = label .. ": " .. (CFG[key] and "ON" or "OFF")
      b.BackgroundColor3 = CFG[key] and Color3.fromRGB(70, 110, 220) or Color3.fromRGB(45, 45, 56)
    end
    local b = button(y, "", function(btn) CFG[key] = not CFG[key] paint(btn) end)
    paint(b)
  end
  toggle(96, "Autofarm", "autofarm")
  toggle(128, "Auto Dig", "dig")
  toggle(160, "Collect Tokens", "tokens")
  toggle(192, "Auto Convert", "convert")
  button(224, "Field: " .. CFG.field .. "  (click to change)", function(b)
    resolve()
    if not R.zones then say("FlowerZones missing") return end
    local names = {}
    for _, z in ipairs(R.zones:GetChildren()) do names[#names + 1] = z.Name end
    table.sort(names)
    if #names == 0 then return end
    local idx = table.find(names, CFG.field) or 0
    CFG.field = names[(idx % #names) + 1]
    b.Text = "Field: " .. CFG.field .. "  (click to change)"
  end)
  button(256, "Print paths to console", function()
    resolve()
    for k, v in pairs(R) do say(k, v and "OK" or "MISSING") end
  end)

  local function KILL()
    alive = false
    CFG.autofarm = false
    pcall(function() gui:Destroy() end)
    getgenv().BSS_KILL = nil
  end
  getgenv().BSS_KILL = KILL
  local close = mk("TextButton", { Size = UDim2.fromOffset(24, 24), Position = UDim2.new(1, -30, 0, 4), BackgroundTransparency = 1,
    Text = "X", TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.GothamBold, TextSize = 14 }, win)
  close.MouseButton1Click:Connect(KILL)
  UIS.InputBegan:Connect(function(i, gp)
    if not gp and i.KeyCode == Enum.KeyCode.RightShift then win.Visible = not win.Visible end
  end)
  task.spawn(function()
    while alive do
      status.Text = ("  State: %s\n  Pollen: %s / %s\n  Field: %s"):format(state,
        tostring(R.pollen and R.pollen.Value or "?"), tostring(R.capacity and R.capacity.Value or "?"), CFG.field)
      task.wait(0.5)
    end
  end)
  say("5/5 ready")
end)
if not ok then
  warn("[bss] FATAL:", err)
  pcall(function()
    game:GetService("StarterGui"):SetCore("SendNotification", { Title = "BSS error", Text = tostring(err):sub(1, 120), Duration = 15 })
  end)
end
