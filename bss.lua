-- BSS Panel v0.2 (PC). Untested on a live build. Paths marked [UNVERIFIED] are from memory.
-- RightShift = show/hide. Re-running this script replaces the old instance.
if getgenv().BSS_KILL then pcall(getgenv().BSS_KILL) end
local alive = true
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local TS = game:GetService("TweenService")
local HttpService = game:GetService("HttpService")
local lp = Players.LocalPlayer
local httpReq = request or http_request
local conns, gui, logLabel = {}, nil, nil

local CFG = {
  autofarm = false, dig = true, tokens = true, convert = true, antiafk = true,
  field = "Sunflower Field", convertPct = 95, tokenRadius = 45, digCheckSecs = 6,
  follow = false, followName = "",
  webhook = false, webhookUrl = "", webhookMins = 10,
  spy = false,
}
local state, stats = "idle", { converts = 0, start = os.clock() }

---------------------------------------------------------------- log
local logs = {}
local function log(...)
  local t = {}
  for i = 1, select("#", ...) do t[i] = tostring((select(i, ...))) end
  local line = os.date("%H:%M:%S ") .. table.concat(t, " ")
  print("[bss] " .. line)
  logs[#logs + 1] = line
  if #logs > 60 then table.remove(logs, 1) end
  if logLabel then logLabel.Text = table.concat(logs, "\n") end
end

---------------------------------------------------------------- config save/load
local CFG_FILE = "BSSPanel_config.json"
local canFS = writefile and readfile and isfile
local lastSaved = ""
local function saveCfg()
  if not canFS then return false end
  local ok, enc = pcall(HttpService.JSONEncode, HttpService, CFG)
  if not ok then return false end
  if pcall(writefile, CFG_FILE, enc) then lastSaved = enc return true end
  return false
end
if canFS and isfile(CFG_FILE) then
  local ok, d = pcall(function() return HttpService:JSONDecode(readfile(CFG_FILE)) end)
  if ok and type(d) == "table" then
    for k, v in pairs(d) do if CFG[k] ~= nil and type(v) == type(CFG[k]) then CFG[k] = v end end
  end
end
CFG.autofarm, CFG.follow, CFG.spy = false, false, false  -- never auto-start

---------------------------------------------------------------- game paths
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
  R.toolCollect  = find(RS, "Events.ToolCollect")         -- [UNVERIFIED]
  R.hiveCmd      = find(RS, "Events.PlayerHiveCommand")   -- [UNVERIFIED]
  R.pollen       = find(lp, "CoreStats.Pollen")           -- [UNVERIFIED]
  R.capacity     = find(lp, "CoreStats.Capacity")         -- [UNVERIFIED]
  R.honey        = find(lp, "CoreStats.Honey")            -- [UNVERIFIED]
  R.zones        = find(workspace, "FlowerZones")         -- [UNVERIFIED]
  R.hives        = find(workspace, "Honeycombs")          -- [UNVERIFIED]
  R.collectibles = find(workspace, "Collectibles")        -- [UNVERIFIED]
end
resolve()

---------------------------------------------------------------- remote spy + macros
local Captured, capOrder, Macros = {}, {}, {}
local spyOn, hooked, selfFiring = false, false, false

local function installSpy()
  if hooked then return true end
  if not (hookmetamethod and getnamecallmethod) then
    log("spy unavailable: executor lacks hookmetamethod/getnamecallmethod")
    return false
  end
  local old
  local function hook(self, ...)
    local m = getnamecallmethod()
    if spyOn and (m == "FireServer" or m == "InvokeServer") then
      local ours
      if checkcaller then ours = checkcaller() else ours = selfFiring end
      if not ours then
        pcall(function()
          local cn = self.ClassName
          if cn == "RemoteEvent" or cn == "RemoteFunction" then
            local key = self:GetFullName()
            local e = Captured[key]
            if not e then e = { remote = self, count = 0 } Captured[key] = e capOrder[#capOrder + 1] = key end
            e.count += 1
            e.method = m
            e.args = table.pack(...)
          end
        end)
      end
    end
    return old(self, ...)
  end
  local ok, err = pcall(function() old = hookmetamethod(game, "__namecall", newcclosure and newcclosure(hook) or hook) end)
  if not ok then log("spy hook failed:", err) return false end
  hooked = true
  log("remote spy installed")
  return true
end

local function fire(remote, method, args)
  selfFiring = true
  local ok, err = pcall(function()
    if method == "InvokeServer" then remote:InvokeServer(table.unpack(args, 1, args.n))
    else remote:FireServer(table.unpack(args, 1, args.n)) end
  end)
  selfFiring = false
  return ok, err
end

task.spawn(function()
  while alive do
    for _, m in ipairs(Macros) do
      if m.on and os.clock() - m.last >= m.interval then
        m.last = os.clock()
        task.spawn(function()
          local ok, err = fire(m.remote, m.method, m.args)
          m.count += 1
          if not ok then m.on = false log("macro disabled (error):", m.name, err) end
        end)
      end
    end
    task.wait(0.25)
  end
end)

---------------------------------------------------------------- farming logic
local function parts()
  local c = lp.Character
  if not c then return end
  local h, hum = c:FindFirstChild("HumanoidRootPart"), c:FindFirstChildOfClass("Humanoid")
  if h and hum then return h, hum end
end

local function walkTo(pos, timeout, stopIf)
  local hrp, hum = parts()
  if not hrp then task.wait(1) return false end
  hum:MoveTo(pos)
  local t0 = os.clock()
  while alive and os.clock() - t0 < (timeout or 12) and not (stopIf and stopIf()) do
    if (hrp.Position - pos).Magnitude < 6 then return true end
    task.wait(0.1)
  end
  return (hrp.Position - pos).Magnitude < 10
end

local function myHivePos()
  if not R.hives then return nil end
  for _, h in ipairs(R.hives:GetChildren()) do
    local owner = h:FindFirstChild("Owner")              -- [UNVERIFIED] ObjectValue
    if owner and owner.Value == lp then return h:GetPivot().Position end
  end
end

local function fieldPos()
  local f = R.zones and R.zones:FindFirstChild(CFG.field)
  if not f then log("field not found:", CFG.field) return nil end
  return f:IsA("BasePart") and f.Position or f:GetPivot().Position
end

local function full()
  return R.pollen and R.capacity and R.capacity.Value > 0
    and R.pollen.Value >= R.capacity.Value * (CFG.convertPct / 100)
end

local function farmStop() return not (alive and CFG.autofarm) end

local function collectTokens(center)
  if not (CFG.tokens and R.collectibles) then return end
  for _, p in ipairs(R.collectibles:GetChildren()) do
    if farmStop() or full() then return end
    if p:IsA("BasePart") and (p.Position - center).Magnitude <= CFG.tokenRadius then
      walkTo(p.Position, 4, farmStop)
    end
  end
end

local function doConvert()
  if not (CFG.convert and R.hiveCmd and R.pollen) then log("convert gated off (missing remote or stats)") return end
  local pos = myHivePos()
  if not pos then log("own hive not found; convert skipped") return end
  state = "converting"
  walkTo(pos, 20, farmStop)
  local before = R.pollen.Value
  fire(R.hiveCmd, "FireServer", table.pack("ToggleHoneyMaking"))   -- [UNVERIFIED] args
  task.wait(4)
  if R.pollen.Value >= before then log("WARN: Pollen did not drop after convert -> wrong args or not at pad") end
  stats.converts += 1
  local t0 = os.clock()
  while R.pollen.Value > 0 and os.clock() - t0 < 120 and not farmStop() do task.wait(1) end
end

local lastRise, lastPollen = os.clock(), 0
local function farmStep()
  if not CFG.autofarm then state = "idle" task.wait(0.3) return end
  if not (R.zones and R.pollen) then resolve() end
  local fp = fieldPos()
  if not fp then state = "field missing" task.wait(2) return end
  state = "to field"
  walkTo(fp, 25, farmStop)
  state = "farming"
  lastRise, lastPollen = os.clock(), R.pollen and R.pollen.Value or 0
  while not farmStop() and not full() do
    if CFG.dig and R.toolCollect then fire(R.toolCollect, "FireServer", { n = 0 }) end   -- [UNVERIFIED] args
    collectTokens(fp)
    if R.pollen then
      if R.pollen.Value > lastPollen then lastRise = os.clock() end
      lastPollen = R.pollen.Value
      if os.clock() - lastRise > CFG.digCheckSecs then
        log("WARN: Pollen not rising -> not in field, no tool, or wrong remote args")
        lastRise = os.clock()
      end
    end
    task.wait(0.15)
  end
  if not farmStop() then doConvert() end
end
task.spawn(function()
  while alive do
    local ok, err = pcall(farmStep)
    if not ok then log("farm error:", err) task.wait(2) end
    task.wait(0.1)
  end
  state = "stopped"
end)

-- follow player (turn Autofarm off first)
task.spawn(function()
  while alive do
    task.wait(0.4)
    if CFG.follow and not CFG.autofarm and CFG.followName ~= "" then
      pcall(function()
        local q, target = CFG.followName:lower(), nil
        for _, p in ipairs(Players:GetPlayers()) do
          if p ~= lp and (p.Name:lower():find(q, 1, true) or p.DisplayName:lower():find(q, 1, true)) then target = p break end
        end
        local tr = target and target.Character and target.Character:FindFirstChild("HumanoidRootPart")
        local hrp, hum = parts()
        if tr and hrp and (tr.Position - hrp.Position).Magnitude > 8 then hum:MoveTo(tr.Position) end
      end)
    end
  end
end)

-- anti-AFK
local okVU, VU = pcall(function() return game:GetService("VirtualUser") end)
if okVU and VU then
  conns[#conns + 1] = lp.Idled:Connect(function()
    if CFG.antiafk then pcall(function() VU:CaptureController() VU:ClickButton2(Vector2.new()) end) end
  end)
end

-- webhook
local function statusText()
  return ("BSS | state: %s | pollen %s/%s | honey %s | converts %d | uptime %dm"):format(
    state, tostring(R.pollen and R.pollen.Value or "?"), tostring(R.capacity and R.capacity.Value or "?"),
    tostring(R.honey and R.honey.Value or "?"), stats.converts, math.floor((os.clock() - stats.start) / 60))
end
local function sendWebhook(text)
  if not CFG.webhookUrl:match("^https://") then return false, "set an https:// webhook URL" end
  if not httpReq then return false, "executor has no request()" end
  local ok, res = pcall(httpReq, { Url = CFG.webhookUrl, Method = "POST",
    Headers = { ["Content-Type"] = "application/json" }, Body = HttpService:JSONEncode({ content = text }) })
  if not ok then return false, tostring(res) end
  local code = type(res) == "table" and res.StatusCode or 0
  if code >= 200 and code < 300 then return true end
  return false, "HTTP " .. tostring(code)
end
task.spawn(function()
  local last = os.clock()
  while alive do
    task.wait(5)
    if CFG.webhook and os.clock() - last >= math.max(1, CFG.webhookMins) * 60 then
      last = os.clock()
      local ok, err = sendWebhook(statusText())
      if not ok then log("webhook:", err) end
    end
  end
end)

-- autosave
task.spawn(function()
  while alive do
    task.wait(10)
    local ok, enc = pcall(HttpService.JSONEncode, HttpService, CFG)
    if ok and enc ~= lastSaved then saveCfg() end
  end
end)

---------------------------------------------------------------- UI helpers
local C = {
  bg = Color3.fromRGB(15, 15, 19), side = Color3.fromRGB(20, 20, 26), card = Color3.fromRGB(30, 30, 38),
  hover = Color3.fromRGB(40, 40, 50), accent = Color3.fromRGB(88, 130, 255), off = Color3.fromRGB(62, 62, 74),
  txt = Color3.fromRGB(230, 230, 236), dim = Color3.fromRGB(135, 135, 148), line = Color3.fromRGB(45, 45, 56),
}
local function new(class, props, kids)
  local i = Instance.new(class)
  for k, v in pairs(props or {}) do i[k] = v end
  for _, k in ipairs(kids or {}) do k.Parent = i end
  return i
end
local function corner(r) return new("UICorner", { CornerRadius = UDim.new(0, r or 6) }) end
local function pad(l, t) return new("UIPadding", { PaddingLeft = UDim.new(0, l), PaddingRight = UDim.new(0, l), PaddingTop = UDim.new(0, t or 0), PaddingBottom = UDim.new(0, t or 0) }) end
local ord = 0
local function nx() ord += 1 return ord end
local function listLayout(p) return new("UIListLayout", { Padding = UDim.new(0, p or 6), SortOrder = Enum.SortOrder.LayoutOrder }) end

local function guiParent()
  local ok, h = pcall(function() return gethui and gethui() end)
  if ok and h then return h end
  if pcall(function() return game:GetService("CoreGui").Name end) then return game:GetService("CoreGui") end
  return lp:WaitForChild("PlayerGui")
end

gui = new("ScreenGui", { Name = "BSSPanel", ResetOnSpawn = false, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
gui.Parent = guiParent()

local win = new("Frame", { Size = UDim2.fromOffset(660, 430), Position = UDim2.new(0.5, -330, 0.5, -215),
  BackgroundColor3 = C.bg, Active = true, ClipsDescendants = true, Parent = gui },
  { corner(10), new("UIStroke", { Color = C.line, Thickness = 1 }) })
local bar = new("Frame", { Size = UDim2.new(1, 0, 0, 36), BackgroundColor3 = C.side, Parent = win })
new("Frame", { Size = UDim2.new(0, 3, 0, 18), Position = UDim2.fromOffset(12, 9), BackgroundColor3 = C.accent, Parent = bar }, { corner(2) })
new("TextLabel", { Size = UDim2.new(1, -120, 1, 0), Position = UDim2.fromOffset(24, 0), BackgroundTransparency = 1,
  Text = "BSS Panel  v0.2   ·   RightShift: hide", TextXAlignment = Enum.TextXAlignment.Left,
  TextColor3 = C.txt, Font = Enum.Font.GothamBold, TextSize = 13, Parent = bar })
local body = new("Frame", { Size = UDim2.new(1, 0, 1, -36), Position = UDim2.fromOffset(0, 36), BackgroundTransparency = 1, Parent = win })

local function barBtn(txt, x, fn)
  local b = new("TextButton", { Size = UDim2.fromOffset(28, 24), Position = UDim2.new(1, x, 0, 6), BackgroundTransparency = 1,
    Text = txt, TextColor3 = C.dim, Font = Enum.Font.GothamBold, TextSize = 15, Parent = bar })
  b.MouseEnter:Connect(function() b.TextColor3 = C.txt end)
  b.MouseLeave:Connect(function() b.TextColor3 = C.dim end)
  b.MouseButton1Click:Connect(fn)
end

-- dragging
local dragging, dragStart, startPos
bar.InputBegan:Connect(function(i)
  if i.UserInputType == Enum.UserInputType.MouseButton1 then dragging, dragStart, startPos = true, i.Position, win.Position end
end)
conns[#conns + 1] = UIS.InputChanged:Connect(function(i)
  if dragging and i.UserInputType == Enum.UserInputType.MouseMovement then
    local d = i.Position - dragStart
    win.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
  end
end)
conns[#conns + 1] = UIS.InputEnded:Connect(function(i)
  if i.UserInputType == Enum.UserInputType.MouseButton1 then dragging = false end
end)
conns[#conns + 1] = UIS.InputBegan:Connect(function(i, gp)
  if not gp and i.KeyCode == Enum.KeyCode.RightShift then win.Visible = not win.Visible end
end)

local function KILL()
  alive = false
  CFG.autofarm, CFG.follow, spyOn = false, false, false
  saveCfg()
  for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
  if gui then gui:Destroy() end
  getgenv().BSS_KILL = nil
end
getgenv().BSS_KILL = KILL

local minimized = false
barBtn("–", -64, function()
  minimized = not minimized
  body.Visible = not minimized
  win.Size = minimized and UDim2.fromOffset(660, 36) or UDim2.fromOffset(660, 430)
end)
barBtn("X", -32, KILL)

-- sidebar + pages
local side = new("Frame", { Size = UDim2.new(0, 128, 1, 0), BackgroundColor3 = C.side, Parent = body },
  { new("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder }), pad(8, 8) })
local pages, tabBtns = {}, {}
local function showTab(name)
  for n, p in pairs(pages) do
    p.Visible = (n == name)
    tabBtns[n].BackgroundColor3 = (n == name) and C.accent or C.side
    tabBtns[n].TextColor3 = (n == name) and Color3.new(1, 1, 1) or C.dim
  end
end
local function addTab(name)
  local page = new("ScrollingFrame", { Size = UDim2.new(1, -140, 1, -12), Position = UDim2.fromOffset(134, 6),
    BackgroundTransparency = 1, Visible = false, ScrollBarThickness = 4, ScrollBarImageColor3 = C.off,
    CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, BorderSizePixel = 0, Parent = body },
    { listLayout(6), new("UIPadding", { PaddingRight = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8) }) })
  local b = new("TextButton", { Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = C.side, Text = name, TextColor3 = C.dim,
    Font = Enum.Font.GothamMedium, TextSize = 13, LayoutOrder = nx(), AutoButtonColor = false, Parent = side }, { corner(6) })
  b.MouseButton1Click:Connect(function() showTab(name) end)
  pages[name], tabBtns[name] = page, b
  return page
end

local function header(page, text)
  new("TextLabel", { Size = UDim2.new(1, 0, 0, 22), BackgroundTransparency = 1, Text = text:upper(), TextXAlignment = Enum.TextXAlignment.Left,
    TextColor3 = C.accent, Font = Enum.Font.GothamBold, TextSize = 11, LayoutOrder = nx(), Parent = page })
end
local function note(page, text)
  return new("TextLabel", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, Text = text,
    TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
    TextColor3 = C.dim, Font = Enum.Font.Gotham, TextSize = 12, LayoutOrder = nx(), Parent = page })
end
local function card(page, h)
  return new("Frame", { Size = UDim2.new(1, 0, 0, h or 30), BackgroundColor3 = C.card, LayoutOrder = nx(), Parent = page }, { corner(6) })
end
local function toggle(page, text, key, cb)
  local r = new("TextButton", { Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = C.card, Text = "", AutoButtonColor = false, LayoutOrder = nx(), Parent = page }, { corner(6) })
  new("TextLabel", { Size = UDim2.new(1, -60, 1, 0), Position = UDim2.fromOffset(10, 0), BackgroundTransparency = 1, Text = text,
    TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = C.txt, Font = Enum.Font.Gotham, TextSize = 13, Parent = r })
  local pill = new("Frame", { Size = UDim2.fromOffset(34, 16), Position = UDim2.new(1, -44, 0.5, -8), BackgroundColor3 = C.off, Parent = r }, { corner(8) })
  local knob = new("Frame", { Size = UDim2.fromOffset(12, 12), Position = UDim2.fromOffset(2, 2), BackgroundColor3 = Color3.new(1, 1, 1), Parent = pill }, { corner(6) })
  local function paint()
    local on = CFG[key]
    TS:Create(pill, TweenInfo.new(0.12), { BackgroundColor3 = on and C.accent or C.off }):Play()
    TS:Create(knob, TweenInfo.new(0.12), { Position = on and UDim2.fromOffset(20, 2) or UDim2.fromOffset(2, 2) }):Play()
  end
  paint()
  r.MouseButton1Click:Connect(function() CFG[key] = not CFG[key] paint() if cb then cb(CFG[key]) end end)
  return paint
end
local function input(page, text, key, w, isNum, minv)
  local r = card(page)
  new("TextLabel", { Size = UDim2.new(1, -(w + 20), 1, 0), Position = UDim2.fromOffset(10, 0), BackgroundTransparency = 1, Text = text,
    TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = C.txt, Font = Enum.Font.Gotham, TextSize = 13, Parent = r })
  local box = new("TextBox", { Size = UDim2.fromOffset(w, 22), Position = UDim2.new(1, -(w + 8), 0.5, -11), BackgroundColor3 = C.bg,
    Text = tostring(CFG[key]), TextColor3 = C.txt, Font = Enum.Font.Gotham, TextSize = 12, ClearTextOnFocus = false,
    ClipsDescendants = true, TextXAlignment = Enum.TextXAlignment.Left, Parent = r }, { corner(4), pad(6) })
  box.FocusLost:Connect(function()
    if isNum then
      local n = tonumber(box.Text)
      if n and n >= (minv or 0) then CFG[key] = n else box.Text = tostring(CFG[key]) end
    else CFG[key] = box.Text end
  end)
end
local function button(page, text, cb)
  local b = new("TextButton", { Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = C.card, Text = text, TextColor3 = C.txt,
    Font = Enum.Font.GothamMedium, TextSize = 13, LayoutOrder = nx(), AutoButtonColor = false, Parent = page }, { corner(6) })
  b.MouseEnter:Connect(function() b.BackgroundColor3 = C.hover end)
  b.MouseLeave:Connect(function() b.BackgroundColor3
b.MouseButton1Click:Connect(cb)
  return b
end
local function clear(box) for _, c in ipairs(box:GetChildren()) do if not c:IsA("UIListLayout") then c:Destroy() end end end
local function holder(page)
  return new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, LayoutOrder = nx(), Parent = page }, { listLayout(4) })
end

---------------------------------------------------------------- pages
-- Home
local home = addTab("Home")
header(home, "Status")
local statusLbl = new("TextLabel", { Size = UDim2.new(1, 0, 0, 78), BackgroundColor3 = C.card, TextWrapped = true,
  TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, TextColor3 = C.txt,
  Font = Enum.Font.Gotham, TextSize = 13, LayoutOrder = nx(), Parent = home }, { corner(6), pad(10, 8) })
task.spawn(function()
  while alive do
    statusLbl.Text = ("State: %s\nPollen: %s / %s\nField: %s\nConverts: %d    Uptime: %dm"):format(state,
      tostring(R.pollen and R.pollen.Value or "?"), tostring(R.capacity and R.capacity.Value or "?"), CFG.field,
      stats.converts, math.floor((os.clock() - stats.start) / 60))
    task.wait(0.5)
  end
end)
header(home, "Executor features")
local feats = {
  { "writefile / readfile (config saving)", canFS }, { "request (webhook)", httpReq },
  { "hookmetamethod (remote spy)", hookmetamethod and getnamecallmethod }, { "setclipboard (copy log)", setclipboard },
  { "gethui", gethui },
}
local ft = {}
for _, f in ipairs(feats) do ft[#ft + 1] = (f[2] and "✓  " or "✗  ") .. f[1] end
note(home, table.concat(ft, "\n"))

-- Farming
local farm = addTab("Farming")
header(farm, "Farming")
do
  local holderF = holder(farm)
  local btn = new("TextButton", { Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = C.card, Text = "Field: " .. CFG.field, TextColor3 = C.txt,
    Font = Enum.Font.GothamMedium, TextSize = 13, LayoutOrder = 1, AutoButtonColor = false, Parent = holderF }, { corner(6) })
  local list = new("ScrollingFrame", { Size = UDim2.new(1, 0, 0, 120), BackgroundColor3 = C.bg, Visible = false, ScrollBarThickness = 4,
    CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, LayoutOrder = 2, BorderSizePixel = 0, Parent = holderF }, { corner(6), new("UIListLayout") })
  btn.MouseButton1Click:Connect(function()
    list.Visible = not list.Visible
    if not list.Visible then return end
    clear(list)
    if not R.zones then resolve() end
    if not R.zones then log("workspace.FlowerZones missing") return end
    local names = {}
    for _, z in ipairs(R.zones:GetChildren()) do names[#names + 1] = z.Name end
    table.sort(names)
    for _, n in ipairs(names) do
      local o = new("TextButton", { Size = UDim2.new(1, 0, 0, 24), BackgroundTransparency = 1, Text = n, TextColor3 = C.txt,
        Font = Enum.Font.Gotham, TextSize = 13, Parent = list })
      o.MouseButton1Click:Connect(function() CFG.field = n btn.Text = "Field: " .. n list.Visible = false end)
    end
  end)
end
toggle(farm, "Autofarm", "autofarm")
toggle(farm, "Auto Dig", "dig")
toggle(farm, "Collect Tokens", "tokens")
toggle(farm, "Auto Convert at hive", "convert")
input(farm, "Convert at capacity %", "convertPct", 60, true, 1)
input(farm, "Token radius (studs)", "tokenRadius", 60, true, 1)
note(farm, "Not built in: Sprinkler, Scorching/Pop/Gummy Star, Blooms, Petals, Bubbles, Sprouts, Puffshrooms, Badges. They need real remote data. Capture each in Debug > Remote Spy, then replay it from Actions.")
header(farm, "Follow player")
toggle(farm, "Follow player (Autofarm must be off)", "follow")
input(farm, "Player name", "followName", 160, false)
header(farm, "Misc")
toggle(farm, "Anti-AFK", "antiafk")

-- Actions (capture + macros)
local actions = addTab("Actions")
header(actions, "How it works")
note(actions, "1) Debug > turn on Remote Spy.  2) Do the action in game once (place sprinkler, use a toy, collect planter...).  3) Press Refresh here, then + Macro on the captured remote.  4) Set the interval in seconds and switch it on. Macros live for this session only.")
button(actions, "Refresh", function() getgenv().BSS_RENDER() end)
header(actions, "Captured remotes (newest first)")
local capBox = holder(actions)
header(actions, "Macros")
local macroBox = holder(actions)
local function renderActions()
  clear(capBox) clear(macroBox)
  if #capOrder == 0 then note(capBox, "Nothing captured yet.") end
  for idx = #capOrder, math.max(1, #capOrder - 29), -1 do
    local key = capOrder[idx]
    local e = Captured[key]
    local r = card(capBox)
    new("TextLabel", { Size = UDim2.new(1, -80, 1, 0), Position = UDim2.fromOffset(10, 0), BackgroundTransparency = 1,
      Text = ("%s  x%d  (%d args)"):format(key:match("[^%.]+%.[^%.]+$") or key, e.count, e.args and e.args.n or 0),
      TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd, TextColor3 = C.txt, Font = Enum.Font.Gotham, TextSize = 12, Parent = r })
    local add = new("TextButton", { Size = UDim2.fromOffset(66, 22), Position = UDim2.new(1, -72, 0.5, -11), BackgroundColor3 = C.accent,
      Text = "+ Macro", TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.GothamMedium, TextSize = 12, Parent = r }, { corner(4) })
    add.MouseButton1Click:Connect(function()
      Macros[#Macros + 1] = { name = key:match("[^%.]+$") or key, remote = e.remote, method = e.method, args = e.args or { n = 0 },
        interval = 30, on = false, last = 0, count = 0 }
      renderActions()
    end)
  end
  if #Macros == 0 then note(macroBox, "No macros yet.") end
  for i, m in ipairs(Macros) do
    local r = card(macroBox)
    new("TextLabel", { Size = UDim2.new(1, -190, 1, 0), Position = UDim2.fromOffset(10, 0), BackgroundTransparency = 1,
      Text = ("%s  (ran %d)"):format(m.name, m.count), TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
      TextColor3 = C.txt, Font = Enum.Font.Gotham, TextSize = 12, Parent = r })
    local box = new("TextBox", { Size = UDim2.fromOffset(52, 22), Position = UDim2.new(1, -176, 0.5, -11), BackgroundColor3 = C.bg,
      Text = tostring(m.interval), TextColor3 = C.txt, Font = Enum.Font.Gotham, TextSize = 12, ClearTextOnFocus = false, Parent = r }, { corner(4) })
    box.FocusLost:Connect(function()
      local n = tonumber(box.Text)
      if n and n >= 0.5 then m.interval = n else box.Text = tostring(m.interval) end
    end)
    local tg = new("TextButton", { Size = UDim2.fromOffset(52, 22), Position = UDim2.new(1, -118, 0.5, -11),
      BackgroundColor3 = m.on and C.accent or C.off, Text = m.on and "ON" or "OFF", TextColor3 = Color3.new(1, 1, 1),
      Font = Enum.Font.GothamBold, TextSize = 12, Parent = r }, { corner(4) })
    tg.MouseButton1Click:Connect(function()
      m.on = not m.on
      tg.Text, tg.BackgroundColor3 = m.on and "ON" or "OFF", m.on and C.accent or C.off
    end)
    local del = new("TextButton", { Size = UDim2.fromOffset(26, 22), Position = UDim2.new(1, -60, 0.5, -11), BackgroundColor3 = C.off,
      Text = "X", TextColor3 = C.txt, Font = Enum.Font.GothamBold, TextSize = 12, Parent = r }, { corner(4) })
    del.MouseButton1Click:Connect(function() m.on = false table.remove(Macros, i) renderActions() end)
    new("TextLabel", { Size = UDim2.fromOffset(26, 22), Position = UDim2.new(1, -30, 0.5, -11), BackgroundTransparency = 1,
      Text = "s", TextColor3 = C.dim, Font = Enum.Font.Gotham, TextSize = 11, Parent = r })
  end
end
getgenv().BSS_RENDER = renderActions
renderActions()

-- Combat / Quests / Planters / Toys / RBC (honest placeholders)
local NOTES = {
  Combat   = "No built-in fighting: mob/boss paths and attack logic are not confirmed, so none is invented. Capture an attack/ability remote and replay it from Actions.",
  Quests   = "No built-in quest logic. Capture the quest accept/submit remotes with Remote Spy and replay them from Actions.",
  Planters = "No built-in planter logic. Place and collect a planter once with Remote Spy on, then add both remotes as macros in Actions.",
  Toys     = "No built-in toy logic. Use each toy once with Remote Spy on, then add its remote as an interval macro in Actions.",
  RBC      = "Not built. Needs the challenge's real remotes; capture them the same way and replay from Actions.",
}
for _, n in ipairs({ "Combat", "Quests", "Planters", "Toys", "RBC" }) do
  local pg = addTab(n)
  header(pg, n)
  note(pg, NOTES[n])
  button(pg, "Open Actions", function() showTab("Actions") end)
end

-- Webhook
local wh = addTab("Webhook")
header(wh, "Discord webhook")
toggle(wh, "Send status on an interval", "webhook")
input(wh, "Webhook URL", "webhookUrl", 300, false)
input(wh, "Every (minutes, min 1)", "webhookMins", 60, true, 1)
local whLbl = note(wh, "")
button(wh, "Send test message", function()
  local ok, err = sendWebhook(statusText())
  whLbl.Text = ok and "Sent." or ("Failed: " .. tostring(err))
end)
note(wh, "The URL is stored in the local config file. Treat that file as a secret.")

-- Config
local cfgPg = addTab("Config")
header(cfgPg, "Config")
note(cfgPg, canFS and ("Settings autosave every 10s to " .. CFG_FILE .. " in your executor's workspace folder and load on start. Autofarm and Follow always start off.")
  or "Your executor has no writefile/readfile, so settings can't be saved.")
button(cfgPg, "Save now", function() log(saveCfg() and "config saved" or "save failed / unsupported") end)
button(cfgPg, "Unload script", KILL)

-- Debug
local dbg = addTab("Debug")
header(dbg, "Verification")
local paintSpy
paintSpy = toggle(dbg, "Remote Spy (hooks __namecall, off by default)", "spy", function(on)
  if on then
    if installSpy() then spyOn = true else CFG.spy = false paintSpy() end
  else spyOn = false end
end)
button(dbg, "Print path status", function()
  resolve()
  for k, v in pairs(R) do log(k, v and "OK" or "MISSING") end
end)
button(dbg, "Dump ReplicatedStorage.Events", function()
  local e = find(RS, "Events")
  if not e then log("Events MISSING") return end
  for _, c in ipairs(e:GetChildren()) do log("Events:", c.Name, c.ClassName) end
end)
button(dbg, "Dump FlowerZones", function()
  resolve()
  if not R.zones then log("FlowerZones MISSING") return end
  for _, c in ipairs(R.zones:GetChildren()) do log("Zone:", c.Name) end
end)
button(dbg, "Dump player stats", function()
  local cs = find(lp, "CoreStats")
  if not cs then log("CoreStats MISSING") return end
  for _, c in ipairs(cs:GetChildren()) do log("Stat:", c.Name, c.ClassName, c.Value) end
end)
button(dbg, "Dump token names (Collectibles)", function()
  resolve()
  if not R.collectibles then log("Collectibles MISSING") return end
  local seen, list = {}, {}
  for _, c in ipairs(R.collectibles:GetDescendants()) do
    if c:IsA("BasePart") and not seen[c.Name] and #list < 30 then seen[c.Name] = true list[#list + 1] = c.Name end
  end
  log("token names:", #list == 0 and "(none right now)" or table.concat(list, ", "))
end)
button(dbg, "Copy log", function()
  if setclipboard then setclipboard(table.concat(logs, "\n")) log("log copied") else log("setclipboard unsupported") end
end)
button(dbg, "Clear log", function() logs = {} if logLabel then logLabel.Text = "" end end)
logLabel = new("TextLabel", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = C.bg,
  TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = table.concat(logs, "\n"),
  TextColor3 = C.dim, Font = Enum.Font.Code, TextSize = 12, LayoutOrder = nx(), Parent = dbg }, { corner(6), pad(8, 6) })

showTab("Farming")
log("panel loaded; paths missing are listed under Debug > Print path status")      
