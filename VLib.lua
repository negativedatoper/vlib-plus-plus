--[[
    VLib++ - Vaehz UI Library (trimmed and modified for MAS Code Interpreter)
    Original: https://github.com/IcantAffordSynapse/vaehzlib (src.lua, fetched 2026-11-28)
    Changes in this version:
      - Trimmed to the controls MAS Code Interpreter uses: window/tabs, label,
        button, toggle, textbox, dropdown. No runtime HttpGet or loadstring.
      - Added Tab:CreateSlider (bound drag, clamped value).
      - Icon fonts are cached, drag connections are released.
      - Button actions no longer wait for the press flash.
      - Default toggles no longer run callbacks while the window is built.
      - Long textbox labels wrap instead of sliding under the input.
      - UpdateTheme only writes TextColor3 on text objects, and PaintedIcon
        reads host colour on text objects only.
    Usage:
      local VLib = loadstring(readfile("VLib.lua"))() -- or require it
      local Window = VLib:CreateWindow({ Title = "My UI" })
--]]
local VLib = (function()
--[[
	Vaehz UI Library
	Pro of AI
]]
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
----------------------------------------------------------------------
-- Theme
----------------------------------------------------------------------
local Theme = {
	Background = Color3.fromRGB(16, 16, 16),
	Secondary  = Color3.fromRGB(27, 27, 27),
	Element    = Color3.fromRGB(34, 34, 34),
	ElementHover = Color3.fromRGB(42, 42, 42),
	Off        = Color3.fromRGB(55, 55, 55),
	Stroke     = Color3.fromRGB(171, 171, 171),
	Text       = Color3.fromRGB(255, 255, 255),
	SubText    = Color3.fromRGB(175, 175, 175),
	Accent     = Color3.fromRGB(100, 160, 255),
}
local BUILDER_ICONS = "rbxasset://LuaPackages/Packages/_Index/BuilderIcons/BuilderIcons/BuilderIcons.json"
local FONT_TITLE = Font.new("rbxasset://fonts/families/Jura.json", Enum.FontWeight.Bold)
local FONT_MAIN  = Font.new("rbxasset://fonts/families/Jura.json", Enum.FontWeight.Medium)
-- Icons are created dozens of times; cache the two FontFace objects instead
-- of rebuilding them for every tab/button/chevron.
local FONT_ICON      = Font.new(BUILDER_ICONS, Enum.FontWeight.Regular)
local FONT_ICON_BOLD = Font.new(BUILDER_ICONS, Enum.FontWeight.Bold)
local TI    = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local TI_S  = TweenInfo.new(0.25, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
local STROKE_T = 0.83 -- matches the TopBar stroke
----------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------
-- Which palette slot does this colour come from? Elements are built with the
-- palette baked in, so the slot has to be recovered if a style switch is going
-- to find them again later.
local function themeSlotFor(color)
	if typeof(color) ~= "Color3" then
		return nil
	end
	for key, value in pairs(Theme) do
		if typeof(value) == "Color3" and value == color then
			return key
		end
	end
	return nil
end
local function create(class, props, children)
	local inst = Instance.new(class)
	for k, v in props do
		if k ~= "Parent" then inst[k] = v end
	end
	if children then
		for _, c in children do c.Parent = inst end
	end
	if props.Parent then inst.Parent = props.Parent end
	-- Remember the palette slots this element was painted from. Attribute names
	-- match what Library.UpdateTheme reads.
	if inst:IsA("GuiObject") then
		local bg = themeSlotFor(inst.BackgroundColor3)
		if bg then inst:SetAttribute("ElementColor", bg) end
		if inst:IsA("TextLabel") or inst:IsA("TextButton") or inst:IsA("TextBox") then
			local fg = themeSlotFor(inst.TextColor3)
			if fg then inst:SetAttribute("TextColor", fg) end
		end
	end
	return inst
end
local function corner(parent, r)
	return create("UICorner", { CornerRadius = UDim.new(0, r or 6), Parent = parent })
end
local function stroke(parent, color, trans, thick)
	local slot = themeSlotFor(color or Theme.Stroke)
	if slot and parent then
		parent:SetAttribute("StrokeColor", slot)
	end
	return create("UIStroke", {
		Color = color or Theme.Stroke,
		Transparency = trans or 0.5,
		Thickness = thick or 1,
		Parent = parent,
	})
end
-- UIShadow is a beta instance; guard so the lib never hard-errors if it's absent
local function addShadow(parent, blur, trans)
	local ok, shadow = pcall(function()
		return create("UIShadow", {
			BlurRadius = UDim.new(0, blur or 16),
			Transparency = trans or 0.5,
			Parent = parent,
		})
	end)
	return ok and shadow or nil
end
local function tween(obj, info, props)
	local t = TweenService:Create(obj, info or TI, props)
	t:Play()
	return t
end
local function icon(name, size, filled, color)
	return create("TextLabel", {
		BackgroundTransparency = 1,
		Text = name or "",
		FontFace = filled and FONT_ICON_BOLD or FONT_ICON,
		TextColor3 = color or Theme.Text,
		TextScaled = true,
		Size = UDim2.fromOffset(size or 18, size or 18),
	})
end
-- Draggable window via a handle
local function makeDraggable(frame, handle)
	local dragging, dragInput, startPos, startFramePos, dragEndConnection
	handle.InputBegan:Connect(function(inp)
		if inp.UserInputType == Enum.UserInputType.MouseButton1 or inp.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			startPos = inp.Position
			startFramePos = frame.Position
			-- Release the previous drag's Changed connection first; the old code
			-- left one connected on every drag, so long sessions accumulated them.
			if dragEndConnection then dragEndConnection:Disconnect() end
			dragEndConnection = inp.Changed:Connect(function()
				if inp.UserInputState == Enum.UserInputState.End then
					dragging = false
					if dragEndConnection then
						dragEndConnection:Disconnect()
						dragEndConnection = nil
					end
				end
			end)
		end
	end)
	handle.InputChanged:Connect(function(inp)
		if inp.UserInputType == Enum.UserInputType.MouseMovement or inp.UserInputType == Enum.UserInputType.Touch then
			dragInput = inp
		end
	end)
	UserInputService.InputChanged:Connect(function(inp)
		if inp == dragInput and dragging then
			local delta = inp.Position - startPos
			frame.Position = UDim2.new(
				startFramePos.X.Scale, startFramePos.X.Offset + delta.X,
				startFramePos.Y.Scale, startFramePos.Y.Offset + delta.Y)
		end
	end)
end
-- Edge/corner grab zones that resize a window by dragging. They live in the
-- ScreenGui (not the window) so the borders are never clipped and stay above
-- sibling UI while dragging.
local RESIZE_MIN = Vector2.new(480, 300)
local function makeResizable(frame, root)
	local camera = workspace.CurrentCamera
	local viewportSize = camera and camera.ViewportSize or Vector2.new(1280, 720)
	-- Follow camera changes (resolution switches, fullscreen) without restarting.
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
			local nextSize = camera.ViewportSize
			if nextSize.X > 0 and nextSize.Y > 0 then
				viewportSize = nextSize
			end
		end)
	end
	local minSize = Vector2.new(
		math.min(RESIZE_MIN.X, math.max(240, viewportSize.X - 40)),
		math.min(RESIZE_MIN.Y, math.max(180, viewportSize.Y - 40))
	)
	local resizing = false
	local startPos, startSize, startTopLeft, endConnection, activeEdge
	local sizeChanged
	local touchPanStart, touchPanelStart, dragPanDelta
	local resizeApi = {}
	local function resolveMaxSize()
		return Vector2.new(
			math.max(minSize.X, viewportSize.X - 16),
			math.max(minSize.Y, viewportSize.Y - 16)
		)
	end
	local function clampSize(size)
		local maxSize = resolveMaxSize()
		return Vector2.new(
			math.floor(math.clamp(size.X, minSize.X, maxSize.X)),
			math.floor(math.clamp(size.Y, minSize.Y, maxSize.Y))
		)
	end
	local function positionWithin(position, size, bounds)
		local screen = bounds or viewportSize
		return Vector2.new(
			math.clamp(position.X, 0, math.max(0, screen.X - size.X)),
			math.clamp(position.Y, 0, math.max(0, screen.Y - size.Y))
		)
	end
	-- Move the frame so its top-left lands on target after the size change that
	-- follows. Positions are written as offsets only: the frame is anchored at its
	-- centre, so writing AbsolutePosition directly would teleport it off screen.
	local function shiftTo(target, nextSize)
		local anchor = frame.AnchorPoint
		local current = frame.AbsolutePosition
		local currentSize = frame.AbsoluteSize
		local dx = target.X - current.X + anchor.X * (nextSize.X - currentSize.X)
		local dy = target.Y - current.Y + anchor.Y * (nextSize.Y - currentSize.Y)
		if math.abs(dx) < 0.5 and math.abs(dy) < 0.5 then
			return
		end
		local position = frame.Position
		frame.Position = UDim2.new(
			position.X.Scale, math.floor(position.X.Offset + dx),
			position.Y.Scale, math.floor(position.Y.Offset + dy)
		)
	end
	-- Resize about the current centre. Used by Window.SetSize and by drags.
	local function applySize(size)
		local nextSize = clampSize(size)
		local centre = frame.AbsolutePosition + frame.AbsoluteSize * 0.5
		shiftTo(positionWithin(centre - nextSize * 0.5, nextSize), nextSize)
		frame.Size = UDim2.fromOffset(nextSize.X, nextSize.Y)
		if sizeChanged then
			task.defer(sizeChanged, nextSize)
		end
	end
	resizeApi.applySize = applySize
	resizeApi.minSize = minSize
	-- Shrink back into view when the viewport itself gets smaller.
	root = root or game:GetService("CoreGui")
	root:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		local screen = root.AbsoluteSize
		if screen.X < 1 or screen.Y < 1 then
			return
		end
		local maxSize = Vector2.new(
			math.max(minSize.X, screen.X - 16),
			math.max(minSize.Y, screen.Y - 16)
		)
		local size = frame.AbsoluteSize
		local nextSize = Vector2.new(
			math.floor(math.min(size.X, maxSize.X)),
			math.floor(math.min(size.Y, maxSize.Y))
		)
		local target = positionWithin(frame.AbsolutePosition, nextSize, screen)
		shiftTo(target, nextSize)
		if nextSize ~= size then
			frame.Size = UDim2.fromOffset(nextSize.X, nextSize.Y)
			if sizeChanged then
				task.defer(sizeChanged, nextSize)
			end
		end
	end)
	local function addHandle(name, edge, anchor, cursor)
		-- Position from the same scale vector as AnchorPoint so each handle sits on
		-- its edge; the 3px nudge straddles the border so the outside half is
		-- grabbable too.
		local nudgeX = anchor.X == 0 and -3 or (anchor.X == 1 and 3 or 0)
		local nudgeY = anchor.Y == 0 and -3 or (anchor.Y == 1 and 3 or 0)
		local handle = create("TextButton", {
			Name = name,
			Text = "",
			AutoButtonColor = false,
			BackgroundTransparency = 1,
			AnchorPoint = anchor,
			Position = UDim2.new(anchor.X, nudgeX, anchor.Y, nudgeY),
			Size = UDim2.new(),
			BorderSizePixel = 0,
			ZIndex = 50,
			Parent = frame,
		})
		if cursor then
			pcall(function() handle.MouseIcon = cursor end)
		end
		-- Plain connections: the window's own buttons (tabs, text boxes) must not
		-- swallow a drag that starts on a resize edge.
		handle.InputBegan:Connect(function(input)
			if input.UserInputType ~= Enum.UserInputType.MouseButton1
				and input.UserInputType ~= Enum.UserInputType.Touch then
				return
			end
			if UserInputService.TouchEnabled and not UserInputService.MouseEnabled then
				if not handle.TouchPanActive then
					touchPanStart = input.Position
					touchPanelStart = frame.Position
					handle.TouchPanActive = true
				end
				return
			end
			resizing = true
			activeEdge = edge
			startPos = input.Position
			startSize = frame.AbsoluteSize
			startTopLeft = frame.AbsolutePosition
			if endConnection then endConnection:Disconnect() end
			endConnection = input.Changed:Connect(function()
				if input.UserInputState == Enum.UserInputState.End then
					resizing = false
					activeEdge = nil
					if endConnection then
						endConnection:Disconnect()
						endConnection = nil
					end
				end
			end)
		end)
		return handle
	end
	-- Grow the window from a drag: the edge opposite the handle stays put, so a
	-- corner drag expands towards the cursor instead of pushing the window
	-- across the screen (the frame is anchored at its centre).
	local function dragBy(edge, delta)
		local width = startSize.X + (edge.right and delta.X or 0) - (edge.left and delta.X or 0)
		local height = startSize.Y + (edge.bottom and delta.Y or 0) - (edge.top and delta.Y or 0)
		local nextSize = clampSize(Vector2.new(width, height))
		local target = Vector2.new(
			startTopLeft.X - (edge.left and (nextSize.X - startSize.X) or 0),
			startTopLeft.Y - (edge.top and (nextSize.Y - startSize.Y) or 0)
		)
		shiftTo(positionWithin(target, nextSize), nextSize)
		frame.Size = UDim2.fromOffset(nextSize.X, nextSize.Y)
		if sizeChanged then
			task.defer(sizeChanged, nextSize)
		end
	end
	UserInputService.InputChanged:Connect(function(input)
		if not resizing or not activeEdge then return end
		if input.UserInputType ~= Enum.UserInputType.MouseMovement
			and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		if UserInputService.TouchEnabled and not UserInputService.MouseEnabled then
			if handle.TouchPanActive then
				dragPanDelta = input.Position - touchPanStart
				frame.Position = UDim2.new(
					touchPanelStart.X.Scale, touchPanelStart.X.Offset + dragPanDelta.X,
					touchPanelStart.Y.Scale, touchPanelStart.Y.Offset + dragPanDelta.Y)
				return
			end
		end
		dragBy(activeEdge, input.Position - startPos)
	end)
	local cursorPath = "rbxasset://textures/SystemCursors/"
	local diagonal = cursorPath .. "sizenwse.png"
	-- Handles are parented to the window and anchored in scale, so the window's
	-- own AnchorPoint (0.5, 0.5) cancels out and each handle sits on its edge.
	-- Deriving UDim2 offsets from AbsolutePosition would double-apply that.
	local handles = {
		left = addHandle("ResizeLeft", { left = true }, Vector2.new(0, 0.5), cursorPath .. "sizewe.png"),
		right = addHandle("ResizeRight", { right = true }, Vector2.new(1, 0.5), cursorPath .. "sizewe.png"),
		top = addHandle("ResizeTop", { top = true }, Vector2.new(0.5, 0), cursorPath .. "sizens.png"),
		bottom = addHandle("ResizeBottom", { bottom = true }, Vector2.new(0.5, 1), cursorPath .. "sizens.png"),
		bottomLeft = addHandle("ResizeBottomLeft", { left = true, bottom = true }, Vector2.new(0, 1), diagonal),
		bottomRight = addHandle("ResizeBottomRight", { right = true, bottom = true }, Vector2.new(1, 1), diagonal),
		topLeft = addHandle("ResizeTopLeft", { left = true, top = true }, Vector2.new(0, 0), diagonal),
		topRight = addHandle("ResizeTopRight", { right = true, top = true }, Vector2.new(1, 0), diagonal),
	}
	handles.left.Size = UDim2.new(0, 6, 1, -40)
	handles.right.Size = UDim2.new(0, 6, 1, -40)
	handles.top.Size = UDim2.new(1, -40, 0, 6)
	handles.bottom.Size = UDim2.new(1, -40, 0, 6)
	handles.bottomLeft.Size = UDim2.fromOffset(14, 14)
	handles.bottomRight.Size = UDim2.fromOffset(14, 14)
	handles.topLeft.Size = UDim2.fromOffset(14, 14)
	handles.topRight.Size = UDim2.fromOffset(14, 14)
	local function syncHandles()
		local visible = frame.Visible
		local screen = root.AbsoluteSize
		local inset = root.IgnoreGuiInset and 0 or 36
		local position = frame.AbsolutePosition
		local size = frame.AbsoluteSize
		-- Edges outside the screen cannot be grabbed, so hide those handles.
		handles.left.Visible = visible and position.X > 0
		handles.right.Visible = visible and position.X + size.X < screen.X
		handles.top.Visible = visible and position.Y > 0
		handles.topLeft.Visible = visible and position.X > 0 and position.Y > 0
		handles.topRight.Visible = visible and position.X + size.X < screen.X and position.Y > 0
		handles.bottom.Visible = visible and position.Y + size.Y < screen.Y + inset
		handles.bottomLeft.Visible = visible and position.X > 0 and position.Y + size.Y < screen.Y + inset
		handles.bottomRight.Visible = visible and position.X + size.X < screen.X
			and position.Y + size.Y < screen.Y + inset
	end
	resizeApi.onSizeChanged = function(callback) sizeChanged = callback end
	frame:GetPropertyChangedSignal("AbsolutePosition"):Connect(syncHandles)
	frame:GetPropertyChangedSignal("AbsoluteSize"):Connect(syncHandles)
	frame:GetPropertyChangedSignal("Visible"):Connect(syncHandles)
	task.defer(syncHandles)
	return resizeApi
end
local function clamp(v, lo, hi)
	if v < lo then
		return lo
	elseif v > hi then
		return hi
	end
	return v
end
local function bindDrag(region, onUpdate)
	local dragging = false
	local function upd(inp)
		local ap, sz = region.AbsolutePosition, region.AbsoluteSize
		local ax = clamp((inp.Position.X - ap.X) / sz.X, 0, 1)
		local ay = clamp((inp.Position.Y - ap.Y) / sz.Y, 0, 1)
		onUpdate(ax, ay)
	end
	region.InputBegan:Connect(function(inp)
		if inp.UserInputType == Enum.UserInputType.MouseButton1 or inp.UserInputType == Enum.UserInputType.Touch then
			dragging = true; upd(inp)
		end
	end)
	region.InputEnded:Connect(function(inp)
		if inp.UserInputType == Enum.UserInputType.MouseButton1 or inp.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end)
	UserInputService.InputChanged:Connect(function(inp)
		if dragging and (inp.UserInputType == Enum.UserInputType.MouseMovement or inp.UserInputType == Enum.UserInputType.Touch) then
			upd(inp)
		end
	end)
end
local function getGuiParent()
	if gethui then
		-- A destroyed executor container (client reinjected, GUI torn down) is
		-- still returned by gethui(); parenting into it would hide the whole UI.
		local ok, container = pcall(function()
			local hidden = gethui()
			return hidden.Parent ~= nil and hidden or nil
		end)
		if ok and container then
			return container
		end
	end
	local ok, cg = pcall(function()
		return (cloneref and cloneref(game:GetService("CoreGui"))) or game:GetService("CoreGui")
	end)
	return ok and cg or game:GetService("CoreGui")
end
----------------------------------------------------------------------
-- Library root
----------------------------------------------------------------------
local Library = {}
local ScreenGui = create("ScreenGui", {
	Name = "VaehzUI",
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 999,
})
pcall(function() if syn and syn.protect_gui then syn.protect_gui(ScreenGui) end end)
ScreenGui.Parent = getGuiParent()
----------------------------------------------------------------------
-- Window
----------------------------------------------------------------------
function Library:CreateWindow(cfg)
	cfg = cfg or {}
	if cfg.Accent then Theme.Accent = cfg.Accent end
	-- Store resize state in a side table, not on the Frame: CoreGui rejects
	-- assigning new members to instances.
	local Window = { Tabs = {}, _current = nil }
	-- Plain Frame, not a CanvasGroup: rendering the whole window (and the
	-- editor text inside it) through a group canvas blurs small text.
	local BG = create("Frame", {
		Name = "Window",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 0),
		Size = UDim2.fromOffset(532, 410),
		BackgroundColor3 = Theme.Background,
		BackgroundTransparency = 0.05,
		BorderSizePixel = 0,
		Parent = ScreenGui,
	})
	corner(BG, 6)
	stroke(BG, Theme.Stroke, 0.5)
	addShadow(BG, 20, 0.5)
	-- Top bar
	local TopBar = create("Frame", {
		Name = "TopBar",
		BackgroundColor3 = Theme.Secondary,
		BackgroundTransparency = 0.05,
		Size = UDim2.new(1, 0, 0, 45),
		BorderSizePixel = 0,
		ZIndex = 5,
		Parent = BG,
	})
	TopBar:SetAttribute("ElementColor", "Secondary")
	stroke(TopBar, Theme.Stroke, STROKE_T)
	addShadow(TopBar, 10, 0.86)
	local titleLabel = create("TextLabel", {
		Name = "Title", Text = cfg.Title or "Lib Name",
		FontFace = FONT_TITLE, TextColor3 = Theme.Text, TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
		BackgroundTransparency = 1, AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 16, 0.5, 0), Size = UDim2.new(1, -130, 0, 22),
		Parent = TopBar,
	})
	Window._title = titleLabel
	local function ctrlBtn(iconName, offsetX, hoverColor)
		local b = create("TextButton", {
			Text = "", AutoButtonColor = false, BackgroundColor3 = Theme.Element,
			BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, offsetX, 0.5, 0), Size = UDim2.fromOffset(26, 26),
			Parent = TopBar,
		})
		corner(b, 6)
		local ic = icon(iconName, 16, false, Theme.SubText)
		ic.AnchorPoint = Vector2.new(0.5, 0.5)
		ic.Position = UDim2.new(0.5, 0, 0.5, 0)
		ic.Parent = b
		b.MouseEnter:Connect(function()
			tween(b, TI, { BackgroundTransparency = 0 })
			tween(ic, TI, { TextColor3 = hoverColor or Theme.Text })
		end)
		b.MouseLeave:Connect(function()
			tween(b, TI, { BackgroundTransparency = 1 })
			tween(ic, TI, { TextColor3 = Theme.SubText })
		end)
		return b
	end
	-- Extra close handlers, so the window can hand its teardown to the script
	-- that owns it instead of only destroying its own ScreenGui.
	local closeHooks = {}
	local CloseBtn = ctrlBtn("x", -10, Color3.fromRGB(255, 90, 90))
	local MinBtn   = ctrlBtn("minus", -42, Theme.Text)
	-- Small minimized logo: shows the window title when minimized.
	local MiniLogo = create("TextButton", {
		Name = "MiniLogo", Text = cfg.Title or "Lib Name",
		AutoButtonColor = false, BackgroundTransparency = 1,
		FontFace = FONT_TITLE, TextColor3 = Theme.Text, TextSize = 16,
		Size = UDim2.new(1, 0, 1, 0),
		Parent = BG,
	})
	MiniLogo.Visible = false
	-- Body
	local Body = create("Frame", {
		Name = "Body", BackgroundTransparency = 1,
		Position = UDim2.new(0, 0, 0, 45), Size = UDim2.new(1, 0, 1, -45),
		Parent = BG,
	})
	-- Tab list (left)
	local TabList = create("ScrollingFrame", {
		Name = "TabList", BackgroundColor3 = Theme.Secondary, BackgroundTransparency = 0.2,
		BorderSizePixel = 0, Size = UDim2.new(0, 140, 1, 0),
		CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 3, ScrollBarImageColor3 = Theme.Stroke, ScrollBarImageTransparency = 0.5,
		Parent = Body,
	}, {
		create("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }),
		create("UIPadding", { PaddingTop = UDim.new(0, 8), PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }),
	})
	-- Content (right)
	local Content = create("Frame", {
		Name = "Content", BackgroundTransparency = 1,
		Position = UDim2.new(0, 141, 0, 0), Size = UDim2.new(1, -141, 1, 0),
		Parent = Body,
	})
	-- Divider between sidebar and content
	create("Frame", {
		Name = "SideDivider", BackgroundColor3 = Theme.Stroke, BackgroundTransparency = STROKE_T,
		BorderSizePixel = 0, Position = UDim2.new(0, 140, 0, 0), Size = UDim2.new(0, 1, 1, 0),
		ZIndex = 2, Parent = Body,
	})
	makeDraggable(BG, TopBar)
	-- The minimized strip is the logo button, so allow dragging it too.
	makeDraggable(BG, MiniLogo)
	-- Close / minimize
	CloseBtn.Activated:Connect(function()
		-- A handler that returns true has taken over, so the default vanish
		-- (which would leave the owner's connections and world objects alive)
		-- is skipped.
		local handled = false
		for _, handler in ipairs(closeHooks) do
			local ok, result = pcall(handler)
			if ok and result then
				handled = true
			end
		end
		if handled then
			return
		end
		tween(BG, TI, { BackgroundTransparency = 1, Size = UDim2.fromOffset(BG.AbsoluteSize.X, 0) })
		task.wait(0.18); ScreenGui:Destroy()
	end)
	local minimized = false
	-- Remember the last expanded size and place so restoring does not reset
	-- them to the default 532x410 in the middle of the screen.
	local lastExpandedSize = BG.Size
	local lastExpandedPos = BG.Position
	BG:GetPropertyChangedSignal("Size"):Connect(function()
		if not minimized and BG.Size.Y.Offset > 60 then
			lastExpandedSize = BG.Size
		end
	end)
	local function expandWindow()
		local t = tween(BG, TI_S, { Size = lastExpandedSize, Position = lastExpandedPos })
		-- Keep minimized true while the restore tween runs, so the size
		-- tracker does not save an intermediate size.
		t.Completed:Once(function()
			Body.Visible = true
			TopBar.Visible = true
			MiniLogo.Visible = false
			minimized = false
		end)
	end
	local function minimizeWindow()
		minimized = true
		-- Save the expanded size and place before the shrink tween.
		lastExpandedSize = BG.Size
		lastExpandedPos = BG.Position
		Body.Visible = false
		TopBar.Visible = false
		MiniLogo.Visible = true
		-- Dock the small strip at the top edge of the screen so it does not
		-- block the view in the middle.
		tween(BG, TI_S, {
			Size = UDim2.fromOffset(math.max(BG.AbsoluteSize.X, 532), 45),
			Position = UDim2.new(0.5, 0, 0, 30),
		})
	end
	MinBtn.Activated:Connect(function()
		if minimized then
			expandWindow()
		else
			minimizeWindow()
		end
	end)
	-- Clicking the minimized logo expands the window. A drag moves the strip
	-- instead of expanding it.
	local miniPressPos
	MiniLogo.InputBegan:Connect(function(inp)
		if inp.UserInputType == Enum.UserInputType.MouseButton1 or inp.UserInputType == Enum.UserInputType.Touch then
			miniPressPos = BG.Position
		end
	end)
	MiniLogo.Activated:Connect(function()
		if miniPressPos and BG.Position ~= miniPressPos then
			miniPressPos = nil
			return
		end
		miniPressPos = nil
		expandWindow()
	end)
	-- Toggle visibility keybind (desktop)
	local hidden = false
	local function inputShouldToggle(inp)
		if inp.UserInputType == Enum.UserInputType.Keyboard then
			return inp.KeyCode == (cfg.ToggleKey or Enum.KeyCode.RightShift)
		end
		if not UserInputService.TouchEnabled or UserInputService.MouseEnabled then
			return false
		end
		return inp.UserInputType == Enum.UserInputType.Touch and r120TapTimer and r120TapTimer[inputTapCount] == r120TapStartTime
	end
	local r120TapTimer = {}
	local r120TapStartTime = 0
	local inputTapCount = 0
	UserInputService.InputBegan:Connect(function(inp, gp)
		if gp then return end
		if inputShouldToggle(inp) then
			hidden = not hidden
			BG.Visible = not hidden
			return
		end
		if UserInputService.TouchEnabled and not UserInputService.MouseEnabled then
			if inp.UserInputType == Enum.UserInputType.Touch then
				inputTapCount += 1
				r120TapTimer[inputTapCount] = tick()
				if inputTapCount == 1 then
					r120TapStartTime = tick()
				end
				local function clear()
					for k in pairs(r120TapTimer) do
						r120TapTimer[k] = nil
					end
					inputTapCount = 0
				end
				task.delay(0.12, clear)
			end
		end
		return
	end
	)
	----------------------------------------------------------------
	-- Tabs
	----------------------------------------------------------------
	function Window:CreateTab(tcfg)
		tcfg = tcfg or {}
		local Tab = { _order = 0 }
		local btn = create("TextButton", {
			Text = "", AutoButtonColor = false, BackgroundColor3 = Theme.Element,
			BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 34),
			Parent = TabList,
		})
		corner(btn, 6)
		local ic = icon(tcfg.Icon or "circle", 18, false, Theme.SubText)
		ic.AnchorPoint = Vector2.new(0, 0.5)
		ic.Position = UDim2.new(0, 8, 0.5, 0)
		ic.Parent = btn
		ic:SetAttribute("TextColor", "Accent")
		local nameLbl = create("TextLabel", {
			BackgroundTransparency = 1, Text = tcfg.Name or "Tab",
			FontFace = FONT_MAIN, TextColor3 = Theme.SubText, TextSize = 14,
			TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
			AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 34, 0.5, 0),
			Size = UDim2.new(1, -40, 1, 0), Parent = btn,
		})
		nameLbl:SetAttribute("TextColor", "Text")
		-- Frame rather than CanvasGroup: grouping the page rasterises the
		-- TextBox glyphs, which reads as blurry code at 12-13px.
		local pageWrap = create("Frame", {
			Name = "Page", BackgroundTransparency = 1, BorderSizePixel = 0,
			Size = UDim2.new(1, 0, 1, 0), Visible = false, ClipsDescendants = true,
			Parent = Content,
		})
		local page = create("ScrollingFrame", {
			BackgroundTransparency = 1, BorderSizePixel = 0,
			Size = UDim2.new(1, 0, 1, 0), CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollBarThickness = 3,
			ScrollBarImageColor3 = Theme.Stroke, ScrollBarImageTransparency = 0.5,
			Parent = pageWrap,
		}, {
			create("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }),
			create("UIPadding", {
				PaddingTop = UDim.new(0, 12), PaddingBottom = UDim.new(0, 12),
				PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12),
			}),
		})
		local function select()
			if Window._current == Tab then return end
			for _, t in Window.Tabs do
				if t ~= Tab then t._wrap.Visible = false end
				tween(t._btn, TI, { BackgroundTransparency = 1 })
				tween(t._icon, TI, { TextColor3 = Theme.SubText })
				tween(t._name, TI, { TextColor3 = Theme.SubText })
			end
			Window._current = Tab
			pageWrap.Visible = true
			pageWrap.Position = UDim2.new(0.04, 0, 0, 0)
			tween(pageWrap, TI_S, { Position = UDim2.new(0, 0, 0, 0) })
			tween(btn, TI, { BackgroundTransparency = 0 })
			tween(ic, TI, { TextColor3 = Theme.Accent })
			tween(nameLbl, TI, { TextColor3 = Theme.Text })
		end
		btn.MouseEnter:Connect(function()
			if not pageWrap.Visible then tween(btn, TI, { BackgroundTransparency = 0.6 }) end
		end)
		btn.MouseLeave:Connect(function()
			if not pageWrap.Visible then tween(btn, TI, { BackgroundTransparency = 1 }) end
		end)
		btn.Activated:Connect(select)
		Tab._btn, Tab._icon, Tab._name, Tab._page, Tab._wrap, Tab._select = btn, ic, nameLbl, page, pageWrap, select
		table.insert(Window.Tabs, Tab)
		if #Window.Tabs == 1 then select() end
		-- shared row factory
		local function newRow(height)
			Tab._order += 1
			local row = create("Frame", {
				BackgroundColor3 = Theme.Element, Size = UDim2.new(1, 0, 0, height or 34),
				LayoutOrder = Tab._order, BorderSizePixel = 0, Parent = page,
			})
			corner(row, 6)
			stroke(row, Theme.Stroke, STROKE_T)
			return row
		end
		------------------------------------------------------------
		-- 1. Label
		------------------------------------------------------------
		function Tab:CreateLabel(text)
			Tab._order += 1
			local row = create("Frame", {
				BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0),
				AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = Tab._order,
				BorderSizePixel = 0, Parent = page,
			})
			local lbl = create("TextLabel", {
				BackgroundTransparency = 1, Text = text or "Label",
				FontFace = FONT_MAIN, TextColor3 = Theme.SubText, TextSize = 13,
				TextXAlignment = Enum.TextXAlignment.Left, TextWrapped = true,
				AutomaticSize = Enum.AutomaticSize.Y, Size = UDim2.new(1, -8, 0, 0),
				Position = UDim2.new(0, 4, 0, 0), Parent = row,
			})
			create("UIPadding", { PaddingTop = UDim.new(0, 3), PaddingBottom = UDim.new(0, 3), Parent = row })
			return { Set = function(_, t) lbl.Text = t end, Instance = row }
		end
		------------------------------------------------------------
		-- 2. Button
		------------------------------------------------------------
		function Tab:CreateButton(bcfg)
			bcfg = bcfg or {}
			Tab._order += 1
			local btnEl = create("TextButton", {
				Text = "", AutoButtonColor = false, BackgroundColor3 = Theme.Element,
				Size = UDim2.new(1, 0, 0, 36), LayoutOrder = Tab._order, BorderSizePixel = 0, Parent = page,
			})
			corner(btnEl, 6); stroke(btnEl, Theme.Stroke, STROKE_T)
			btnEl:SetAttribute("ElementColor", "Element")
			btnEl:SetAttribute("StrokeColor", "Stroke")
			create("TextLabel", {
				BackgroundTransparency = 1, Text = bcfg.Name or "Button",
				FontFace = FONT_MAIN, TextColor3 = Theme.Text, TextSize = 14,
				Size = UDim2.new(1, 0, 1, 0), Parent = btnEl,
			})
			btnEl.MouseEnter:Connect(function() tween(btnEl, TI, { BackgroundColor3 = Theme.ElementHover }) end)
			btnEl.MouseLeave:Connect(function() tween(btnEl, TI, { BackgroundColor3 = Theme.Element }) end)
			btnEl.Activated:Connect(function()
				tween(btnEl, TI, { BackgroundColor3 = Theme.Accent })
				-- Do not hold the callback behind the press flash; schedule the
				-- reset and run the action immediately.
				task.delay(0.12, function()
					if btnEl.Parent then
						tween(btnEl, TI, { BackgroundColor3 = Theme.Element })
					end
				end)
				if bcfg.Callback then task.spawn(bcfg.Callback) end
			end)
			return { Instance = btnEl }
		end
		------------------------------------------------------------
		-- 3. Toggle
		------------------------------------------------------------
		function Tab:CreateToggle(tocfg)
			tocfg = tocfg or {}
			local state = tocfg.Default or false
			local row = newRow(36)
			local btnEl = create("TextButton", { Text = "", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, 0), Parent = row })
			create("TextLabel", {
				BackgroundTransparency = 1, Text = tocfg.Name or "Toggle",
				FontFace = FONT_MAIN, TextColor3 = Theme.Text, TextSize = 14,
				TextXAlignment = Enum.TextXAlignment.Left, AnchorPoint = Vector2.new(0, 0.5),
				Position = UDim2.new(0, 10, 0.5, 0), Size = UDim2.new(1, -70, 1, 0), Parent = btnEl,
			})
			local track = create("Frame", {
				BackgroundColor3 = state and Theme.Accent or Theme.Off,
				AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -10, 0.5, 0),
				Size = UDim2.fromOffset(40, 20), BorderSizePixel = 0, Parent = btnEl,
			})
			-- A toggle repaints its own track, so it only needs to know it has one.
			track:SetAttribute("ToggleTrack", true)
			corner(track, 10)
			local knob = create("Frame", {
				BackgroundColor3 = Theme.Text, AnchorPoint = Vector2.new(0, 0.5),
				Position = state and UDim2.new(1, -18, 0.5, 0) or UDim2.new(0, 2, 0.5, 0),
				Size = UDim2.fromOffset(16, 16), BorderSizePixel = 0, Parent = track,
			})
			corner(knob, 8)
			knob:SetAttribute("ElementColor", "Text")
			track:SetAttribute("ToggleShown", state == true)
			local api = {}
			function api:Set(v)
				state = v
				track:SetAttribute("ToggleShown", state == true)
				tween(track, TI, { BackgroundColor3 = state and Theme.Accent or Theme.Off })
				tween(knob, TI, { Position = state and UDim2.new(1, -18, 0.5, 0) or UDim2.new(0, 2, 0.5, 0) })
				if tocfg.Callback then task.spawn(tocfg.Callback, state) end
			end
			function api:Get() return state end
			btnEl.Activated:Connect(function() api:Set(not state) end)
			-- Do not fire the callback for the Default state. Callers already own
			-- that state, and startup would otherwise rebuild visuals and write
			-- the settings file several times while the window is still being built.
			api.Instance = row
			return api
		end
		------------------------------------------------------------
		-- Slider
		------------------------------------------------------------
		function Tab:CreateSlider(slcfg)
			slcfg = slcfg or {}
			local min, max = slcfg.Min or 0, slcfg.Max or 100
			local inc = slcfg.Increment or 1
			local value = clamp(slcfg.Default or min, min, max)
			local row = newRow(50)

			create("TextLabel", {
				BackgroundTransparency = 1, Text = slcfg.Name or "Slider",
				FontFace = FONT_MAIN, TextColor3 = Theme.Text, TextSize = 14,
				TextXAlignment = Enum.TextXAlignment.Left, Position = UDim2.new(0, 10, 0, 6),
				Size = UDim2.new(1, -70, 0, 16), Parent = row,
			})
			local valLbl = create("TextLabel", {
				BackgroundTransparency = 1, Text = tostring(value),
				FontFace = FONT_TITLE, TextColor3 = Theme.Accent, TextSize = 14,
				TextXAlignment = Enum.TextXAlignment.Right, AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, -10, 0, 6), Size = UDim2.new(0, 60, 0, 16), Parent = row,
			})
			local track = create("Frame", {
				BackgroundColor3 = Theme.Off, AnchorPoint = Vector2.new(0, 0.5),
				Position = UDim2.new(0, 10, 1, -14), Size = UDim2.new(1, -20, 0, 6),
				BorderSizePixel = 0, Parent = row,
			})
			corner(track, 3)
			local fill = create("Frame", {
				BackgroundColor3 = Theme.Accent, Size = UDim2.new((value - min) / (max - min), 0, 1, 0),
				BorderSizePixel = 0, Parent = track,
			})
			corner(fill, 3)
			local knob = create("Frame", {
				BackgroundColor3 = Theme.Text, AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new((value - min) / (max - min), 0, 0.5, 0),
				Size = UDim2.fromOffset(14, 14), BorderSizePixel = 0, ZIndex = 2, Parent = track,
			})
			corner(knob, 7)

			local api = {}
			local function apply(alpha, fire)
				local raw = min + (max - min) * alpha
				value = clamp(math.floor(raw / inc + 0.5) * inc, min, max)
				local a = (max - min) == 0 and 0 or (value - min) / (max - min)
				fill.Size = UDim2.new(a, 0, 1, 0)
				knob.Position = UDim2.new(a, 0, 0.5, 0)
				valLbl.Text = tostring(value)
				if fire and slcfg.Callback then task.spawn(slcfg.Callback, value) end
			end
			bindDrag(track, function(ax) apply(ax, true) end)
			function api:Set(v) apply((clamp(v, min, max) - min) / (max - min), true) end
			function api:Get() return value end
			api.Instance = row
			return api
		end
		------------------------------------------------------------
		-- 4. Textbox
		------------------------------------------------------------
		function Tab:CreateTextbox(txcfg)
			txcfg = txcfg or {}
			local row = newRow(36)
			create("TextLabel", {
				BackgroundTransparency = 1, Text = txcfg.Name or "Textbox",
				FontFace = FONT_MAIN, TextColor3 = Theme.Text, TextSize = 14,
				TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Center,
				TextWrapped = true, AnchorPoint = Vector2.new(0, 0.5),
				Position = UDim2.new(0, 10, 0.5, 0), Size = UDim2.new(0.4, -10, 1, 0), Parent = row,
			})
			-- wrapper hugs the textbox; textbox grows with text but is clamped so it can't overlap the label
			local boxWrap = create("Frame", {
				BackgroundColor3 = Theme.Secondary, AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, -8, 0.5, 0), Size = UDim2.new(0, 0, 0, 24),
				AutomaticSize = Enum.AutomaticSize.X, ClipsDescendants = true,
				BorderSizePixel = 0, Parent = row,
			}, {
				create("UIPadding", { PaddingLeft = UDim.new(0, 7), PaddingRight = UDim.new(0, 7) }),
			})
			corner(boxWrap, 5)
			boxWrap:SetAttribute("ElementColor", "Secondary")
			local tbStroke = stroke(boxWrap, Theme.Stroke, STROKE_T)
			local tb = create("TextBox", {
				BackgroundTransparency = 1, Text = txcfg.Default or "",
				PlaceholderText = txcfg.Placeholder or "...", PlaceholderColor3 = Theme.SubText,
				FontFace = FONT_MAIN, TextColor3 = Theme.Text, TextSize = 13,
				ClearTextOnFocus = false, TextXAlignment = Enum.TextXAlignment.Left,
				AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.new(0, 0, 1, 0), Parent = boxWrap,
			}, {
				create("UISizeConstraint", {
					MinSize = Vector2.new(txcfg.MinWidth or 56, 0),
					MaxSize = Vector2.new(txcfg.MaxWidth or 180, math.huge),
				}),
			})
			tb.Focused:Connect(function() tween(tbStroke, TI, { Color = Theme.Accent, Transparency = 0.2 }) end)
			tb.FocusLost:Connect(function()
				tween(tbStroke, TI, { Color = Theme.Stroke, Transparency = STROKE_T })
				if txcfg.Callback then task.spawn(txcfg.Callback, tb.Text) end
			end)
			return {
				Set = function(_, t) tb.Text = t end,
				Get = function() return tb.Text end,
				Instance = row,
			}
		end
		------------------------------------------------------------
		-- 5. Dropdown (single or multi, inline expand)
		------------------------------------------------------------
		function Tab:CreateDropdown(dcfg)
			dcfg = dcfg or {}
			local options = dcfg.Options or {}
			local multi = dcfg.Multi or false
			local selected = {}
			if dcfg.Default then
				if type(dcfg.Default) == "table" then
					for _, d in dcfg.Default do selected[d] = true end
				else selected[dcfg.Default] = true end
			end
			local row = newRow(36)
			row.ClipsDescendants = true
			local header = create("TextButton", { Text = "", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 36), Parent = row })
			create("TextLabel", {
				BackgroundTransparency = 1, Text = dcfg.Name or "Dropdown",
				FontFace = FONT_MAIN, TextColor3 = Theme.Text, TextSize = 14,
				TextXAlignment = Enum.TextXAlignment.Left, AnchorPoint = Vector2.new(0, 0.5),
				Position = UDim2.new(0, 10, 0.5, 0), Size = UDim2.new(0.5, 0, 1, 0), Parent = header,
			})
			local valLbl = create("TextLabel", {
				BackgroundTransparency = 1, Text = "",
				FontFace = FONT_MAIN, TextColor3 = Theme.SubText, TextSize = 13,
				TextXAlignment = Enum.TextXAlignment.Right, TextTruncate = Enum.TextTruncate.AtEnd,
				AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -32, 0.5, 0),
				Size = UDim2.new(0.5, -8, 1, 0), Parent = header,
			})
			local chev = icon("chevron-down", 16, false, Theme.SubText)
			chev.AnchorPoint = Vector2.new(1, 0.5)
			chev.Position = UDim2.new(1, -10, 0.5, 0)
			chev.Parent = header
			local list = create("Frame", {
				BackgroundTransparency = 1, Position = UDim2.new(0, 0, 0, 36),
				Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
				Visible = false, Parent = row,
			}, {
				create("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }),
				create("UIPadding", { PaddingLeft = UDim.new(0,8), PaddingRight = UDim.new(0,8), PaddingBottom = UDim.new(0,8) }),
			})
			local function updateValLabel()
				local picked = {}
				for _, o in options do if selected[o] then table.insert(picked, o) end end
				valLbl.Text = #picked == 0 and "None" or table.concat(picked, ", ")
			end
			local api = {}
			local optionBtns = {}
			local function rebuild()
				for _, b in optionBtns do b.btn:Destroy() end
				table.clear(optionBtns)
				for i, opt in options do
					local ob = create("TextButton", {
						Text = "", AutoButtonColor = false, BackgroundColor3 = Theme.Secondary,
						Size = UDim2.new(1, 0, 0, 28), LayoutOrder = i, BorderSizePixel = 0, Parent = list,
					})
					corner(ob, 5)
					ob:SetAttribute("ElementColor", "Secondary")
					local txt = create("TextLabel", {
						BackgroundTransparency = 1, Text = opt, FontFace = FONT_MAIN,
						TextColor3 = selected[opt] and Theme.Accent or Theme.SubText, TextSize = 13,
						TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
						Position = UDim2.new(0, 8, 0, 0), Size = UDim2.new(1, -30, 1, 0), Parent = ob,
					})
					local check = icon("check", 14, false, Theme.Accent)
					check.AnchorPoint = Vector2.new(1, 0.5)
					check.Position = UDim2.new(1, -8, 0.5, 0)
					check.Visible = selected[opt] == true
					check.Parent = ob
					ob.MouseEnter:Connect(function() tween(ob, TI, { BackgroundColor3 = Theme.ElementHover }) end)
					ob.MouseLeave:Connect(function() tween(ob, TI, { BackgroundColor3 = Theme.Secondary }) end)
					ob.Activated:Connect(function()
						if multi then
							selected[opt] = not selected[opt]
						else
							table.clear(selected); selected[opt] = true
						end
						for _, b in optionBtns do
							local on = selected[b.opt] == true
							b.check.Visible = on
							tween(b.txt, TI, { TextColor3 = on and Theme.Accent or Theme.SubText })
						end
						updateValLabel()
						if dcfg.Callback then
							if multi then
								local out = {}
								for _, o in options do if selected[o] then table.insert(out, o) end end
								task.spawn(dcfg.Callback, out)
							else
								task.spawn(dcfg.Callback, opt)
							end
						end
						if not multi then
							task.wait(0.05)
							api._toggle(false)
						end
					end)
					table.insert(optionBtns, { btn = ob, opt = opt, txt = txt, check = check })
				end
				updateValLabel()
			end
			local function openHeight()
				local n = #options
				if n == 0 then return 44 end
				return 36 + (n * 28) + ((n - 1) * 2) + 8
			end
			local open = false
			function api._toggle(force)
				if force ~= nil then open = force else open = not open end
				if open then list.Visible = true end
				tween(row, TI_S, { Size = UDim2.new(1, 0, 0, open and openHeight() or 36) })
				tween(chev, TI, { Rotation = open and 180 or 0 })
				if not open then task.delay(0.12, function() if not open then list.Visible = false end end) end
			end
			header.Activated:Connect(function() api._toggle() end)
			function api:Refresh(newOpts)
				options = newOpts or options
				rebuild()
				if open then api._toggle(true) end
			end
			function api:Set(val)
				table.clear(selected)
				if type(val) == "table" then for _, x in val do selected[x] = true end
				else selected[val] = true end
				rebuild()
			end
			function api:Get()
				local out = {}
				for _, o in options do if selected[o] then table.insert(out, o) end end
				return multi and out or out[1]
			end
			api.Instance = row
			rebuild()
			return api
		end
		------------------------------------------------------------
		-- Sub-tabs: a strip inside the page that swaps which set of rows is
		-- visible. Each sub-tab is a page of its own, and the row factories are
		-- re-pointed at whichever one is showing, so code written for a tab
		-- keeps working after it is split up.
		------------------------------------------------------------
		function Tab:CreateSubTabs(defs)
			defs = defs or {}
			local strip = create("Frame", {
				BackgroundTransparency = 1, BorderSizePixel = 0, Size = UDim2.new(1, 0, 0, 30),
				LayoutOrder = -1, Visible = false, Parent = page,
			})
			create("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				VerticalAlignment = Enum.VerticalAlignment.Center,
				SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6), Parent = strip,
			})
			if Tab._subtabs then
				warn("MAS: this tab already has sub-tabs; only one strip per tab")
				return Tab._subtabs
			end
			local groups = {}
			local buttons = {}
			local current
			local function show(target)
				if current == target then return end
				current = target
				for _, g in ipairs(groups) do
					g.page.Visible = (g == target)
				end
				-- Move the page upvalue itself. Wrapping newRow was not enough:
				-- Tab:CreateLabel and Tab:CreateButton parent their element
				-- straight onto `page`, so every label and button built after
				-- this call piled onto the tab's base page while the sub-page
				-- stayed empty. Everything in this closure reads `page`, so
				-- assigning here re-points the whole set of factories.
				page = target.page
				for _, b in ipairs(buttons) do
					local on = b.group == target
					b.btn.BackgroundColor3 = on and Theme.Element or Theme.Secondary
					b.label.TextColor3 = on and Theme.Text or Theme.SubText
					b.rule.Visible = on
				end
			end
			for index, def in ipairs(defs) do
				local subPage = create("ScrollingFrame", {
					BackgroundTransparency = 1, BorderSizePixel = 0,
					Size = UDim2.new(1, 0, 1, -38), Position = UDim2.new(0, 0, 0, 38),
					CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
					ScrollBarThickness = 3, ScrollBarImageColor3 = Theme.Stroke,
					ScrollBarImageTransparency = 0.5, Visible = false, LayoutOrder = index,
					Parent = page,
				}, {
					create("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }),
					create("UIPadding", {
						PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 12),
						PaddingLeft = UDim.new(0, 0), PaddingRight = UDim.new(0, 0),
					}),
				})
				local group = { page = subPage, order = 0, def = def }
				groups[index] = group
				local btn = create("TextButton", {
					Text = "", AutoButtonColor = false, BackgroundColor3 = Theme.Secondary,
					Size = UDim2.new(0, 0, 0, 26), AutomaticSize = Enum.AutomaticSize.X,
					BorderSizePixel = 0, LayoutOrder = index, Parent = strip,
				})
				corner(btn, 6)
				btn:SetAttribute("ElementColor", "Secondary")
				create("UIPadding", {
					PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10), Parent = btn,
				})
				local label = create("TextLabel", {
					BackgroundTransparency = 1, Text = def.Name or ("Tab " .. index),
					FontFace = FONT_MAIN, TextColor3 = Theme.SubText, TextSize = 13,
					Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, Parent = btn,
				})
				label:SetAttribute("TextColor", "SubText")
				-- A thin accent rule under the active sub-tab; the label colour alone is
				-- easy to miss at 13px against a dark strip.
				local rule = create("Frame", {
					BackgroundColor3 = Theme.Accent, BorderSizePixel = 0,
					Size = UDim2.new(1, -12, 0, 2), Position = UDim2.new(0, 6, 1, -3),
					Visible = false, Parent = btn,
				})
				rule:SetAttribute("ElementColor", "Accent")
				btn.Activated:Connect(function() show(group) end)
				buttons[index] = { btn = btn, label = label, rule = rule, group = group }
			end
			if #groups > 0 then
				strip.Visible = true
				show(groups[1])
			end
			local api = { Instance = strip }
			function api:Get()
				return current and current.def.Name or nil
			end
			function api:Select(name)
				for _, g in ipairs(groups) do
					if g.def.Name == name then
						show(g)
						return true
					end
				end
				return false
			end
			-- The active page, so a caller can parent things that are not rows.
			function api:Page()
				return current and current.page or page
			end
			Tab._subtabs = api
			return api
		end
		return Tab
	end
	-- Repaint every element whose colour came from the palette. Called after a UI
	-- style changes the theme; runtime colours (status labels, errors) carry no
	-- ElementColor attribute and are left alone.
	function Library.UpdateTheme(theme)
		theme = theme or Theme
		for _, obj in ipairs(ScreenGui:GetDescendants()) do
			local key = obj:GetAttribute("ElementColor")
			if type(key) == "string" then
				-- A toggle track keeps its own on/off colour; ask it to repaint.
				local color = theme[key]
				if typeof(color) == "Color3" then
					pcall(function() obj.BackgroundColor3 = color end)
				end
			end
			local strokeKey = obj:GetAttribute("StrokeColor")
			if type(strokeKey) == "string" and typeof(theme[strokeKey]) == "Color3" then
				local line = obj:FindFirstChildOfClass("UIStroke")
				if line then
					line.Color = theme[strokeKey]
				end
			end
			if obj:GetAttribute("ToggleTrack") and type(obj:GetAttribute("ToggleShown")) == "boolean" then
				pcall(function() obj.BackgroundColor3 = obj:GetAttribute("ToggleShown") and theme.Accent or theme.Off end)
			end
			-- Tab icons and names ease back to these, so refresh the resting colour.
			-- Only text-bearing instances carry TextColor3; gating on GuiObject (which
			-- includes Frame) used to throw "TextColor3 is not a valid member" and
			-- abort the whole repaint, leaving every later element unrepainted.
			local textKey = obj:GetAttribute("TextColor")
			if type(textKey) == "string" and typeof(theme[textKey]) == "Color3" and (obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox")) then
				obj.TextColor3 = theme[textKey]
			end
			-- Icons drawn from frames copy their colour once, at paint time.
			if obj:GetAttribute("PaintedIcon") then
				local host = obj.Parent
				local color
				if host and (host:IsA("TextLabel") or host:IsA("TextButton") or host:IsA("TextBox")) then
					color = host.TextColor3
				end
				if host and typeof(color) == "Color3" then
					for _, shape in ipairs(obj:GetChildren()) do
						if shape:IsA("Frame") then
							shape.BackgroundColor3 = color
						end
					end
				end
			end
		end
	end
	local resizer = makeResizable(BG, ScreenGui)
	Window.Instance = BG
	Window.SetSize = function(_, size)
		resizer.applySize(size)
	end
	Window.OnSizeChanged = resizer.onSizeChanged
	Window.OnClose = function(handler)
		table.insert(closeHooks, handler)
	end
	return Window
end
-- The editor builds its own Instances, so expose the palette it should use.
Library.Theme = Theme
return Library
end)()
return VLib
