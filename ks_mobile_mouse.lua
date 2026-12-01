--[[
  KS NEXUS - Mobile PC Mouse Emulator v1.0  (Luau / executor mobile, ex.: Delta)

  - Cursor virtual (seta padrao do Roblox), movido por arrasto relativo no touchpad (estilo Zalith)
  - Toque rapido no touchpad = clique (esquerdo ou direito, conforme o seletor)
  - Joystick que so gera W A S D
  - Seletor ESQ / DIR no canto superior direito
  - Botao SETAS mostra/esconde 4 setas que movem o cursor; botao central SEG segura o clique (arrastar)
  - Botao de pulo no lugar do pulo padrao do mobile
  - Botao CAM: ligado = arrastar gira a camera; desligado = arrastar so move o cursor

  Reexecutar o script remove a instancia anterior.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local ContentProvider = game:GetService("ContentProvider")
local CoreGui = game:GetService("CoreGui")
local vim = game:GetService("VirtualInputManager")
local player = Players.LocalPlayer

local CFG = {
    CursorSensitivity = 2.5,    -- NAO CALIBRADO: ajuste ao gosto (era 1.25)
    TapMaxSeconds = 0.30,
    TapMaxMovePx = 14,
    HoldSeconds = 0.35,         -- dedo parado no touchpad por esse tempo = segura o clique (arrastar)
    CalStep = 50,               -- passo da varredura grossa da calibracao do clique (px)
    CalRange = 400,             -- erro maximo medido em cada direcao (px)
    CursorHotspot = Vector2.new(0.5, 0.5), -- ponto da imagem da seta que fica sobre o clique (0..1); NAO MEDIDO
    ArrowSpeed = 260,           -- px/s do cursor ao segurar uma seta
    StickRadius = 55,
    StickDeadzone = 0.30,
    CursorSize = 36,
    MoveBackend = "VIM",        -- "VIM" (teclas W/A/S/D virtuais) ou "Humanoid" (Humanoid:Move)
    JumpBackend = "VIM",        -- "VIM" (tecla Space virtual) ou "Humanoid" (Humanoid.Jump)
    VimOffset = Vector2.new(0, 0), -- correcao de calibracao caso o clique caia deslocado
    CursorImages = {
        "rbxasset://textures/Cursors/KeyboardMouse/ArrowFarCursor.png",
        "rbxasset://textures/Cursors/KeyboardMouse/ArrowCursor.png",
        "rbxasset://textures/ArrowCursor.png",
    },
}

local env = (getgenv and getgenv()) or _G
if env.KSMouse then
    pcall(env.KSMouse.Destroy)
end

-- ===== estado =====
local state = {
    cursor = Vector2.zero,
    selected = 0,       -- 0 = esquerdo, 1 = direito (SendMouseButtonEvent)
    held = nil,         -- botao segurado (arrastar) ou nil
    camMode = false,
    busy = 0,
    jump = false,
    keys = { W = false, A = false, S = false, D = false },
}
local arrow = { up = false, down = false, left = false, right = false }
local keyCodes = {
    W = Enum.KeyCode.W, A = Enum.KeyCode.A, S = Enum.KeyCode.S, D = Enum.KeyCode.D,
}
local conns = {}
local cursorDirty = true

-- ===== entrada virtual (sempre em pcall: o executor pode negar) =====
-- sent = a * desejado + b, por eixo; preenchido pela calibracao automatica no fim do script
local CAL = { ax = 1, bx = 0, ay = 1, by = 0 }
local function vimPos(p)
    return Vector2.new(
        CAL.ax * p.X + CAL.bx + CFG.VimOffset.X,
        CAL.ay * p.Y + CAL.by + CFG.VimOffset.Y
    )
end
local function vMouseMove(p)
    local q = vimPos(p)
    pcall(vim.SendMouseMoveEvent, vim, q.X, q.Y, game)
end
local function vMouseButton(p, button, down)
    local q = vimPos(p)
    pcall(vim.SendMouseButtonEvent, vim, q.X, q.Y, button, down, game, 0)
end
local function vKey(code, down)
    pcall(vim.SendKeyEvent, vim, down, code, false, game)
end

-- ===== GUI =====
local gui = Instance.new("ScreenGui")
gui.Name = "KSMouseUI"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 999
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
pcall(function()
    gui.ScreenInsets = Enum.ScreenInsets.None
end)

do
    local ok = pcall(function()
        gui.Parent = (gethui and gethui()) or CoreGui
    end)
    if not ok or not gui.Parent then
        gui.Parent = player:WaitForChild("PlayerGui")
    end
end

local function screenSize()
    local s = gui.AbsoluteSize
    if s.X < 1 or s.Y < 1 then
        s = workspace.CurrentCamera.ViewportSize
    end
    return s
end

local COL_OFF = Color3.fromRGB(25, 25, 32)
local COL_ON = Color3.fromRGB(0, 132, 255)

local function round(inst, r)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(r, 0)
    c.Parent = inst
end

local function newButton(text, anchor, pos, size, parent)
    local b = Instance.new("TextButton")
    b.AutoButtonColor = false
    b.AnchorPoint = anchor
    b.Position = pos
    b.Size = size
    b.BackgroundColor3 = COL_OFF
    b.BackgroundTransparency = 0.25
    b.Text = text
    b.TextColor3 = Color3.new(1, 1, 1)
    b.Font = Enum.Font.GothamBold
    b.TextSize = 16
    b.ZIndex = 10
    local s = Instance.new("UIStroke")
    s.Color = Color3.new(1, 1, 1)
    s.Transparency = 0.6
    s.Parent = b
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, 10)
    c.Parent = b
    b.Parent = parent or gui
    return b
end

local function paint(btn, on)
    btn.BackgroundColor3 = on and COL_ON or COL_OFF
end

-- touchpad: cobre a tela inteira, fica atras de todo o resto
local pad = Instance.new("Frame")
pad.Name = "Pad"
pad.Size = UDim2.fromScale(1, 1)
pad.BackgroundTransparency = 1
pad.Active = true
pad.ZIndex = 1
pad.Parent = gui

local function refreshPad()
    pad.Active = (not state.camMode) and state.busy == 0
end

-- cursor
local cursorHolder = Instance.new("Frame")
cursorHolder.AnchorPoint = CFG.CursorHotspot
cursorHolder.Size = UDim2.fromOffset(CFG.CursorSize, CFG.CursorSize)
cursorHolder.BackgroundTransparency = 1
cursorHolder.ZIndex = 50
cursorHolder.Parent = gui

local cursorImg = Instance.new("ImageLabel")
cursorImg.Size = UDim2.fromScale(1, 1)
cursorImg.BackgroundTransparency = 1
cursorImg.ZIndex = 50
cursorImg.Parent = cursorHolder

local cursorFallback = Instance.new("TextLabel")
cursorFallback.Size = UDim2.fromScale(1, 1)
cursorFallback.BackgroundTransparency = 1
cursorFallback.Text = "\u{2196}"
cursorFallback.TextColor3 = Color3.new(1, 1, 1)
cursorFallback.TextStrokeTransparency = 0
cursorFallback.TextSize = CFG.CursorSize
cursorFallback.Font = Enum.Font.GothamBold
cursorFallback.TextXAlignment = Enum.TextXAlignment.Left
cursorFallback.TextYAlignment = Enum.TextYAlignment.Top
cursorFallback.Visible = false
cursorFallback.ZIndex = 50
cursorFallback.Parent = cursorHolder

task.spawn(function()
    for _, path in ipairs(CFG.CursorImages) do
        cursorImg.Image = path
        pcall(ContentProvider.PreloadAsync, ContentProvider, { cursorImg })
        if cursorImg.IsLoaded then
            return
        end
    end
    cursorImg.Image = ""
    cursorHolder.AnchorPoint = Vector2.zero
    cursorFallback.Visible = true
end)

-- seletor de clique (canto superior direito) + SETAS + CAM
local btnLeft = newButton("ESQ", Vector2.new(1, 0), UDim2.new(1, -90, 0, 12), UDim2.fromOffset(70, 40))
local btnRight = newButton("DIR", Vector2.new(1, 0), UDim2.new(1, -12, 0, 12), UDim2.fromOffset(70, 40))
local btnArrows = newButton("SETAS", Vector2.new(1, 0), UDim2.new(1, -90, 0, 60), UDim2.fromOffset(70, 40))
local btnCam = newButton("CAM", Vector2.new(1, 0), UDim2.new(1, -12, 0, 60), UDim2.fromOffset(70, 40))

-- painel de setas
local arrowPanel = Instance.new("Frame")
arrowPanel.AnchorPoint = Vector2.new(1, 0.5)
arrowPanel.Position = UDim2.new(1, -140, 0.55, 0)
arrowPanel.Size = UDim2.fromOffset(164, 164)
arrowPanel.BackgroundTransparency = 1
arrowPanel.Visible = false
arrowPanel.ZIndex = 10
arrowPanel.Parent = gui

local cell = UDim2.fromOffset(52, 52)
local aUp = newButton("\u{2191}", Vector2.zero, UDim2.fromOffset(56, 0), cell, arrowPanel)
local aLeft = newButton("\u{2190}", Vector2.zero, UDim2.fromOffset(0, 56), cell, arrowPanel)
local holdBtn = newButton("SEG", Vector2.zero, UDim2.fromOffset(56, 56), cell, arrowPanel)
local aRight = newButton("\u{2192}", Vector2.zero, UDim2.fromOffset(112, 56), cell, arrowPanel)
local aDown = newButton("\u{2193}", Vector2.zero, UDim2.fromOffset(56, 112), cell, arrowPanel)
holdBtn.TextSize = 14
for _, b in ipairs({ aUp, aLeft, aRight, aDown }) do
    b.TextSize = 26
end

-- joystick (so W A S D)
local stickBase = Instance.new("Frame")
stickBase.AnchorPoint = Vector2.new(0, 1)
stickBase.Position = UDim2.new(0, 40, 1, -40)
stickBase.Size = UDim2.fromOffset(150, 150)
stickBase.BackgroundColor3 = Color3.new(0, 0, 0)
stickBase.BackgroundTransparency = 0.55
stickBase.Active = true
stickBase.ZIndex = 10
round(stickBase, 0.5)
stickBase.Parent = gui

local function stickLabel(txt, ax, ay, px, py)
    local l = Instance.new("TextLabel")
    l.AnchorPoint = Vector2.new(ax, ay)
    l.Position = UDim2.fromScale(px, py)
    l.Size = UDim2.fromOffset(20, 20)
    l.BackgroundTransparency = 1
    l.Text = txt
    l.TextColor3 = Color3.new(1, 1, 1)
    l.TextTransparency = 0.3
    l.Font = Enum.Font.GothamBold
    l.TextSize = 14
    l.ZIndex = 11
    l.Parent = stickBase
end
stickLabel("W", 0.5, 0, 0.5, 0.02)
stickLabel("S", 0.5, 1, 0.5, 0.98)
stickLabel("A", 0, 0.5, 0.02, 0.5)
stickLabel("D", 1, 0.5, 0.98, 0.5)

local knob = Instance.new("Frame")
knob.AnchorPoint = Vector2.new(0.5, 0.5)
knob.Position = UDim2.fromScale(0.5, 0.5)
knob.Size = UDim2.fromOffset(64, 64)
knob.BackgroundColor3 = Color3.fromRGB(230, 230, 235)
knob.BackgroundTransparency = 0.25
knob.ZIndex = 12
round(knob, 0.5)
knob.Parent = stickBase

-- botao de pulo (posicao aproximada do pulo padrao do mobile)
local jumpBtn = newButton("PULO", Vector2.new(1, 1), UDim2.new(1, -40, 1, -40), UDim2.fromOffset(80, 80))
round(jumpBtn, 0.5)
jumpBtn.TextSize = 15

-- ===== esconder controles padrao do mobile =====
local touchGuiPrev
local function hideTouchGui()
    local pg = player:FindFirstChildOfClass("PlayerGui")
    local tg = pg and pg:FindFirstChild("TouchGui")
    if tg and tg:IsA("ScreenGui") then
        if touchGuiPrev == nil then
            touchGuiPrev = tg.Enabled
        end
        tg.Enabled = false
    end
end
hideTouchGui()

-- ===== cursor =====
local function moveCursorBy(d)
    local sz = screenSize()
    state.cursor = Vector2.new(
        math.clamp(state.cursor.X + d.X, 0, sz.X),
        math.clamp(state.cursor.Y + d.Y, 0, sz.Y)
    )
    cursorDirty = true
end
moveCursorBy(screenSize() / 2)

local function sendMouse(button, down)
    cursorImg.ImageColor3 = down and COL_ON or Color3.new(1, 1, 1)
    cursorFallback.TextColor3 = down and COL_ON or Color3.new(1, 1, 1)
    task.spawn(function()
        state.busy += 1
        refreshPad()
        local p = state.cursor
        vMouseMove(p)
        task.wait(0.02)
        vMouseButton(p, button, down)
        task.wait(0.04)
        state.busy -= 1
        refreshPad()
    end)
end

local function clickAt(button)
    task.spawn(function()
        state.busy += 1
        refreshPad()
        local p = state.cursor
        vMouseMove(p)
        task.wait(0.02)
        vMouseButton(p, button, true)
        task.wait(0.03)
        vMouseButton(p, button, false)
        task.wait(0.03)
        state.busy -= 1
        refreshPad()
    end)
end

-- ===== helper de toque em botoes (ignora mouse virtual, so Touch) =====
local function onTouch(btn, began, ended)
    table.insert(conns, btn.InputBegan:Connect(function(input)
        if input.UserInputType ~= Enum.UserInputType.Touch then
            return
        end
        began(input)
        local c
        c = input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End
                or input.UserInputState == Enum.UserInputState.Cancel then
                c:Disconnect()
                if ended then
                    ended()
                end
            end
        end)
    end))
end

-- seletor de clique
local function setSelected(n)
    state.selected = n
    paint(btnLeft, n == 0)
    paint(btnRight, n == 1)
end
setSelected(0)
onTouch(btnLeft, function() setSelected(0) end)
onTouch(btnRight, function() setSelected(1) end)

-- setas visiveis ou nao
onTouch(btnArrows, function()
    arrowPanel.Visible = not arrowPanel.Visible
    paint(btnArrows, arrowPanel.Visible)
end)

-- modo camera
local padTouch, padLast, padT0, padTotal, padDrag
onTouch(btnCam, function()
    state.camMode = not state.camMode
    padTouch = nil
    if padDrag ~= nil then
        local b = padDrag
        padDrag = nil
        sendMouse(b, false)
    end
    paint(btnCam, state.camMode)
    refreshPad()
end)

-- setas movem o cursor enquanto seguradas
local function bindArrow(btn, key)
    onTouch(btn, function()
        arrow[key] = true
        paint(btn, true)
    end, function()
        arrow[key] = false
        paint(btn, false)
    end)
end
bindArrow(aUp, "up")
bindArrow(aDown, "down")
bindArrow(aLeft, "left")
bindArrow(aRight, "right")

-- segurar clique (arrastar)
onTouch(holdBtn, function()
    if state.held == nil then
        state.held = state.selected
        paint(holdBtn, true)
        sendMouse(state.held, true)
    else
        local b = state.held
        state.held = nil
        paint(holdBtn, false)
        sendMouse(b, false)
    end
end)

-- ===== touchpad =====
table.insert(conns, pad.InputBegan:Connect(function(input)
    if input.UserInputType ~= Enum.UserInputType.Touch or padTouch or state.camMode then
        return
    end
    padTouch = input
    padLast = Vector2.new(input.Position.X, input.Position.Y)
    padT0 = os.clock()
    padTotal = 0
    task.delay(CFG.HoldSeconds, function()
        if padTouch == input and padDrag == nil and state.held == nil
            and not state.camMode and padTotal <= CFG.TapMaxMovePx then
            padDrag = state.selected
            sendMouse(padDrag, true)
        end
    end)
    local c
    c = input.Changed:Connect(function()
        if input.UserInputState == Enum.UserInputState.End
            or input.UserInputState == Enum.UserInputState.Cancel then
            c:Disconnect()
            if input ~= padTouch then
                return
            end
            local tap = (os.clock() - padT0) <= CFG.TapMaxSeconds and padTotal <= CFG.TapMaxMovePx
            padTouch = nil
            if padDrag ~= nil then
                local b = padDrag
                padDrag = nil
                sendMouse(b, false)
            elseif tap and not state.camMode and state.held == nil then
                clickAt(state.selected)
            end
        end
    end)
end))

-- ===== joystick =====
local stickTouch, stickStart
local function setMoveKey(name, down)
    if state.keys[name] == down then
        return
    end
    state.keys[name] = down
    if CFG.MoveBackend == "VIM" then
        vKey(keyCodes[name], down)
    end
end

local function updateStick(offset)
    local r = CFG.StickRadius
    local clamped = offset.Magnitude > r and offset.Unit * r or offset
    knob.Position = UDim2.new(0.5, clamped.X, 0.5, clamped.Y)
    local v = clamped / r
    local dz = CFG.StickDeadzone
    setMoveKey("W", v.Y < -dz)
    setMoveKey("S", v.Y > dz)
    setMoveKey("A", v.X < -dz)
    setMoveKey("D", v.X > dz)
end

local function resetStick()
    stickTouch = nil
    knob.Position = UDim2.fromScale(0.5, 0.5)
    for name in pairs(state.keys) do
        setMoveKey(name, false)
    end
end

table.insert(conns, stickBase.InputBegan:Connect(function(input)
    if input.UserInputType ~= Enum.UserInputType.Touch or stickTouch then
        return
    end
    stickTouch = input
    stickStart = Vector2.new(input.Position.X, input.Position.Y)
    local c
    c = input.Changed:Connect(function()
        if input.UserInputState == Enum.UserInputState.End
            or input.UserInputState == Enum.UserInputState.Cancel then
            c:Disconnect()
            if input == stickTouch then
                resetStick()
            end
        end
    end)
end))

table.insert(conns, UIS.InputChanged:Connect(function(input)
    if input.UserInputType ~= Enum.UserInputType.Touch then
        return
    end
    if input == padTouch then
        local pos = Vector2.new(input.Position.X, input.Position.Y)
        local d = pos - padLast
        padLast = pos
        padTotal += d.Magnitude
        if not state.camMode then
            moveCursorBy(d * CFG.CursorSensitivity)
        end
    elseif input == stickTouch then
        updateStick(Vector2.new(input.Position.X, input.Position.Y) - stickStart)
    end
end))

-- ===== pulo =====
local function getHumanoid()
    local ch = player.Character
    return ch and ch:FindFirstChildOfClass("Humanoid")
end

onTouch(jumpBtn, function()
    state.jump = true
    paint(jumpBtn, true)
    if CFG.JumpBackend == "VIM" then
        vKey(Enum.KeyCode.Space, true)
    end
end, function()
    state.jump = false
    paint(jumpBtn, false)
    if CFG.JumpBackend == "VIM" then
        vKey(Enum.KeyCode.Space, false)
    end
end)

-- ===== loop por frame =====
local hideTimer = 0
RunService:BindToRenderStep("KSMouseStep", Enum.RenderPriority.Input.Value + 1, function(dt)
    local ax = (arrow.right and 1 or 0) - (arrow.left and 1 or 0)
    local ay = (arrow.down and 1 or 0) - (arrow.up and 1 or 0)
    if ax ~= 0 or ay ~= 0 then
        moveCursorBy(Vector2.new(ax, ay).Unit * CFG.ArrowSpeed * dt)
    end

    if cursorDirty then
        cursorDirty = false
        cursorHolder.Position = UDim2.fromOffset(state.cursor.X, state.cursor.Y)
        vMouseMove(state.cursor)
    end

    if CFG.MoveBackend == "Humanoid" then
        local hum = getHumanoid()
        if hum then
            local cf = workspace.CurrentCamera.CFrame
            local look = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z)
            local right = Vector3.new(cf.RightVector.X, 0, cf.RightVector.Z)
            local dir = Vector3.zero
            if look.Magnitude > 1e-3 and right.Magnitude > 1e-3 then
                dir = look.Unit * ((state.keys.W and 1 or 0) - (state.keys.S and 1 or 0))
                    + right.Unit * ((state.keys.D and 1 or 0) - (state.keys.A and 1 or 0))
            end
            hum:Move(dir.Magnitude > 0 and dir.Unit or Vector3.zero, false)
        end
    end
    if CFG.JumpBackend == "Humanoid" and state.jump then
        local hum = getHumanoid()
        if hum then
            hum.Jump = true
        end
    end

    hideTimer += dt
    if hideTimer >= 0.5 then
        hideTimer = 0
        hideTouchGui()
    end
end)

-- ===== limpeza =====
local function destroy()
    pcall(function() RunService:UnbindFromRenderStep("KSMouseStep") end)
    for _, c in ipairs(conns) do
        pcall(function() c:Disconnect() end)
    end
    if CFG.MoveBackend == "VIM" then
        for name, down in pairs(state.keys) do
            if down then
                vKey(keyCodes[name], false)
            end
        end
    end
    if state.jump and CFG.JumpBackend == "VIM" then
        vKey(Enum.KeyCode.Space, false)
    end
    if state.held ~= nil then
        vMouseButton(state.cursor, state.held, false)
        state.held = nil
    end
    if padDrag ~= nil then
        vMouseButton(state.cursor, padDrag, false)
        padDrag = nil
    end
    pcall(function()
        local pg = player:FindFirstChildOfClass("PlayerGui")
        local tg = pg and pg:FindFirstChild("TouchGui")
        if tg and touchGuiPrev ~= nil then
            tg.Enabled = touchGuiPrev
        end
    end)
    pcall(function() gui:Destroy() end)
    if env.KSMouse and env.KSMouse.Destroy == destroy then
        env.KSMouse = nil
    end
end
env.KSMouse = { Destroy = destroy }

-- ===== calibracao automatica do clique =====
-- Dois botoes invisiveis cobrem a tela, divididos em uma coordenada conhecida. Um clique virtual
-- cai em um deles ou no outro conforme o erro do VirtualInputManager neste aparelho; o ponto onde
-- a resposta troca de um botao para o outro da o erro exato do eixo.
local function measureOffset(axis, split)
    local sz = screenSize()
    local sideBySide = axis == "x"
    local function makeButton(pos, size)
        local b = Instance.new("TextButton")
        b.Text = ""
        b.AutoButtonColor = false
        b.BorderSizePixel = 0
        b.BackgroundTransparency = 1
        b.ZIndex = 100
        b.Position = pos
        b.Size = size
        b.Parent = gui
        return b
    end
    local first, second
    if sideBySide then
        first = makeButton(UDim2.fromOffset(0, 0), UDim2.new(0, split, 1, 0))
        second = makeButton(UDim2.fromOffset(split, 0), UDim2.new(1, -split, 1, 0))
    else
        first = makeButton(UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, split))
        second = makeButton(UDim2.fromOffset(0, split), UDim2.new(1, 0, 1, -split))
    end
    local landed
    local function watch(btn, tag)
        return btn.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 then
                landed = tag
            end
        end)
    end
    local c1, c2 = watch(first, 1), watch(second, 2)
    local fixed = math.floor((sideBySide and sz.Y or sz.X) / 2)

    local function probe(s)
        landed = nil
        s = math.floor(s + 0.5)
        local x = sideBySide and s or fixed
        local y = sideBySide and fixed or s
        pcall(vim.SendMouseMoveEvent, vim, x, y, game)
        task.wait(0.02)
        pcall(vim.SendMouseButtonEvent, vim, x, y, 0, true, game, 0)
        task.wait(0.03)
        pcall(vim.SendMouseButtonEvent, vim, x, y, 0, false, game, 0)
        task.wait(0.02)
        return landed
    end

    local lo, hi, prevS, prevR
    for s = split - CFG.CalRange, split + CFG.CalRange, CFG.CalStep do
        local r = probe(s)
        if r then
            if r == 2 and prevR == nil then
                break
            end
            if prevR == 1 and r == 2 then
                lo, hi = prevS, s
                break
            end
            prevR, prevS = r, s
        end
    end

    local result
    if lo then
        while hi - lo > 2 do
            local mid = (lo + hi) / 2
            local r = probe(mid)
            if r == 1 then
                lo = mid
            elseif r == 2 then
                hi = mid
            else
                break
            end
        end
        result = (lo + hi) / 2 - split
    end
    c1:Disconnect()
    c2:Disconnect()
    first:Destroy()
    second:Destroy()
    return result
end

local function fitAxis(dA, mA, dB, mB)
    if mA and mB then
        local sA, sB = dA + mA, dB + mB
        local a = (sB - sA) / (dB - dA)
        if math.abs(a - 1) <= 0.03 or a < 0.7 or a > 1.4 then
            return 1, (mA + mB) / 2
        end
        return a, sA - a * dA
    end
    return 1, mA or mB or 0
end

local function calibrate()
    task.wait(0.5)
    local shield = Instance.new("TextButton")
    shield.Text = ""
    shield.AutoButtonColor = false
    shield.BorderSizePixel = 0
    shield.Size = UDim2.fromScale(1, 1)
    shield.BackgroundColor3 = Color3.new(0, 0, 0)
    shield.BackgroundTransparency = 0.6
    shield.ZIndex = 90
    shield.Parent = gui

    local msg = Instance.new("TextLabel")
    msg.AnchorPoint = Vector2.new(0.5, 0)
    msg.Position = UDim2.new(0.5, 0, 0, 14)
    msg.Size = UDim2.fromOffset(620, 30)
    msg.BackgroundTransparency = 1
    msg.TextColor3 = Color3.new(1, 1, 1)
    msg.TextStrokeTransparency = 0.3
    msg.Font = Enum.Font.GothamBold
    msg.TextSize = 15
    msg.ZIndex = 120
    msg.Text = "Calibrando o clique... nao toque na tela"
    msg.Parent = gui

    local sz = screenSize()
    local yA, yB = sz.Y * 0.25, sz.Y * 0.75
    local xA, xB = sz.X * 0.25, sz.X * 0.75
    local myA = measureOffset("y", yA)
    local myB = measureOffset("y", yB)
    local mxA = measureOffset("x", xA)
    local mxB = measureOffset("x", xB)
    CAL.ay, CAL.by = fitAxis(yA, myA, yB, myB)
    CAL.ax, CAL.bx = fitAxis(xA, mxA, xB, mxB)
    shield:Destroy()
    cursorDirty = true

    print(string.format("[KSMouse] medido: xA=%s xB=%s yA=%s yB=%s | tela %.0fx%.0f",
        tostring(mxA), tostring(mxB), tostring(myA), tostring(myB), sz.X, sz.Y))

    if (myA or myB) and (mxA or mxB) then
        msg.Text = string.format("Clique calibrado: x%+.0f y%+.0f | escala x%.2f y%.2f | tela %.0fx%.0f",
            CAL.ax * sz.X / 2 + CAL.bx - sz.X / 2, CAL.ay * sz.Y / 2 + CAL.by - sz.Y / 2,
            CAL.ax, CAL.ay, sz.X, sz.Y)
    else
        msg.Text = "Calibracao sem resposta: o clique virtual nao chegou na interface"
    end
    task.wait(10)
    msg:Destroy()
end

task.spawn(function()
    local ok, err = pcall(calibrate)
    if not ok then
        warn("[KSMouse] calibracao falhou: " .. tostring(err))
    end
end)
