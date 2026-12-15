-- AI Sync Plugin for Roblox Studio
-- Buttons:
--   SEND ("Otpravit II")  : all scripts -> GitHub
--   GET  ("Poluchit ot II"): GitHub -> scripts in Studio (replaces old Source)
-- Settings (GitHub login/repo/token) are saved locally by plugin:SetSetting.

local HttpService = game:GetService("HttpService")
local ChangeHistoryService = game:GetService("ChangeHistoryService")

local PREFIX_DEFAULT = "scripts"

-- ---------- base64 ----------
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local b64enc, b64dec = {}, {}
for i = 1, #B64 do
	local c = B64:sub(i, i)
	b64enc[i - 1] = c
	b64dec[c] = i - 1
end

local function base64Encode(data)
	local out = {}
	for i = 1, #data, 3 do
		local a = data:byte(i)
		local b = data:byte(i + 1)
		local c = data:byte(i + 2)
		local n = a * 65536 + (b or 0) * 256 + (c or 0)
		local c1 = math.floor(n / 262144) % 64
		local c2 = math.floor(n / 4096) % 64
		local c3 = math.floor(n / 64) % 64
		local c4 = n % 64
		table.insert(out, b64enc[c1])
		table.insert(out, b64enc[c2])
		table.insert(out, b and b64enc[c3] or "=")
		table.insert(out, c and b64enc[c4] or "=")
	end
	return table.concat(out)
end

local function base64Decode(data)
	data = data:gsub("%s", "")
	local out = {}
	local buf, bits = 0, 0
	for i = 1, #data do
		local ch = data:sub(i, i)
		if ch == "=" then break end
		local v = b64dec[ch]
		if v then
			buf = buf * 64 + v
			bits = bits + 6
			if bits >= 8 then
				bits = bits - 8
				local byte = math.floor(buf / (2 ^ bits)) % 256
				table.insert(out, string.char(byte))
				buf = buf % (2 ^ bits)
			end
		end
	end
	return table.concat(out)
end

-- ---------- helpers ----------
local function urlPath(path)
	local parts = {}
	for _, seg in ipairs(string.split(path, "/")) do
		table.insert(parts, HttpService:UrlEncode(seg))
	end
	return table.concat(parts, "/")
end

local function cleanName(name)
	return (name:gsub("[/\\]", "_"))
end

local SERVICES = {
	"ServerScriptService", "ReplicatedStorage", "ReplicatedFirst",
	"ServerStorage", "StarterPlayer", "StarterGui", "StarterPack",
	"Workspace", "Lighting",
}

local function collectScripts()
	local found = {}
	for _, serviceName in ipairs(SERVICES) do
		local ok, service = pcall(function() return game:GetService(serviceName) end)
		if ok and service then
			if service:IsA("LuaSourceContainer") then
				table.insert(found, service)
			end
			for _, inst in ipairs(service:GetDescendants()) do
				if inst:IsA("LuaSourceContainer") then
					table.insert(found, inst)
				end
			end
		end
	end
	return found
end

local function scriptToRepoPath(inst, prefix)
	-- path segments from service down to the script
	local segments = {}
	local cur = inst
	while cur and cur ~= game do
		table.insert(segments, 1, cleanName(cur.Name))
		cur = cur.Parent
	end
	local ext = ".luau"
	if inst:IsA("Script") then
		ext = ".server.luau"
	elseif inst:IsA("LocalScript") then
		ext = ".client.luau"
	end
	segments[#segments] = segments[#segments] .. ext
	return prefix .. "/" .. table.concat(segments, "/")
end

local function repoPathToTarget(repoPath, prefix)
	-- returns (serviceName, {segments...}, className) or nil
	local rel = repoPath:sub(#prefix + 2) -- strip "prefix/"
	local parts = string.split(rel, "/")
	if #parts < 2 then return nil end
	local file = parts[#parts]
	table.remove(parts)
	local className = "ModuleScript"
	if file:sub(-12) == ".server.luau" then
		className, file = "Script", file:sub(1, -13)
	elseif file:sub(-12) == ".client.luau" then
		className, file = "LocalScript", file:sub(1, -13)
	elseif file:sub(-5) == ".luau" then
		file = file:sub(1, -6)
	elseif file:sub(-4) == ".lua" then
		file = file:sub(1, -5)
	else
		return nil
	end
	local names = {}
	for _, p in ipairs(parts) do table.insert(names, p) end
	table.insert(names, file)
	return names, className
end

local function findOrCreateScript(names, className)
	local ok, cur = pcall(function() return game:GetService(names[1]) end)
	if not ok or not cur then return nil end
	for i = 2, #names - 1 do
		cur = cur:FindFirstChild(names[i])
		if not cur then return nil end
	end
	local leaf = cur:FindFirstChild(names[#names])
	if leaf then return leaf end
	-- script does not exist yet, but its parent does: create it (new script from AI)
	local created = Instance.new(className)
	created.Name = names[#names]
	created.Parent = cur
	return created
end

-- ---------- UI ----------
local toolbar = plugin:CreateToolbar("AI Sync")
local button = toolbar:CreateButton("AI Sync", "Send/get scripts via GitHub", "rbxassetid://4458901886")
button.ClickableWhenViewportHidden = true

local widget = plugin:CreateDockWidgetPluginGui("AISyncWidget",
	DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Float, false, false, 360, 620, 320, 520))
widget.Title = "AI Sync: GitHub"

local gui = Instance.new("Frame")
gui.Size = UDim2.fromScale(1, 1)
gui.BackgroundColor3 = Color3.fromRGB(32, 33, 38)
gui.BorderSizePixel = 0
gui.Parent = widget

local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 8)
layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
layout.Parent = gui

local pad = Instance.new("UIPadding")
pad.PaddingTop = UDim.new(0, 10)
pad.PaddingLeft = UDim.new(0, 10)
pad.PaddingRight = UDim.new(0, 10)
pad.Parent = gui

local function makeBox(placeholder, savedKey)
	local box = Instance.new("TextBox")
	box.Size = UDim2.new(1, 0, 0, 32)
	box.PlaceholderText = placeholder
	box.Text = plugin:GetSetting(savedKey) or ""
	box.BackgroundColor3 = Color3.fromRGB(45, 46, 52)
	box.TextColor3 = Color3.fromRGB(235, 235, 235)
	box.PlaceholderColor3 = Color3.fromRGB(150, 150, 150)
	box.Font = Enum.Font.SourceSans
	box.TextSize = 15
	box.ClearTextOnFocus = false
	box.Parent = gui
	return box
end

local function makeButton(text, color)
	local b = Instance.new("TextButton")
	b.Size = UDim2.new(1, 0, 0, 42)
	b.Text = text
	b.BackgroundColor3 = color
	b.TextColor3 = Color3.fromRGB(255, 255, 255)
	b.Font = Enum.Font.SourceSansBold
	b.TextSize = 17
	b.Parent = gui
	return b
end

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, 0, 0, 44)
title.BackgroundTransparency = 1
title.TextColor3 = Color3.fromRGB(235, 235, 235)
title.Font = Enum.Font.SourceSansBold
title.TextSize = 15
title.TextWrapped = true
title.Text = "1) Fill once. 2) Friend edits script and clicks SEND. 3) You click GET."
title.Parent = gui

local ownerBox = makeBox("GitHub login (owner)", "ai_owner")
local repoBox = makeBox("Repository name, e.g. my-game", "ai_repo")
local tokenBox = makeBox("GitHub token (Contents: Read and Write)", "ai_token")
local branchBox = makeBox("Branch (usually main)", "ai_branch")
if branchBox.Text == "" then branchBox.Text = "main" end

local sendBtn = makeButton("SEND SCRIPTS TO AI  >>", Color3.fromRGB(46, 140, 80))
local getBtn = makeButton("<<  GET FIXED SCRIPTS", Color3.fromRGB(40, 105, 190))

local pasteBox = Instance.new("TextBox")
pasteBox.Size = UDim2.new(1, 0, 0, 110)
pasteBox.PlaceholderText = "Paste here the text file from AI, then click APPLY below"
pasteBox.Text = ""
pasteBox.MultiLine = true
pasteBox.ClearTextOnFocus = false
pasteBox.BackgroundColor3 = Color3.fromRGB(45, 46, 52)
pasteBox.TextColor3 = Color3.fromRGB(235, 235, 235)
pasteBox.PlaceholderColor3 = Color3.fromRGB(150, 150, 150)
pasteBox.Font = Enum.Font.Code
pasteBox.TextSize = 12
pasteBox.TextXAlignment = Enum.TextXAlignment.Left
pasteBox.TextYAlignment = Enum.TextYAlignment.Top
pasteBox.Parent = gui

local applyBtn = makeButton("APPLY PASTED FROM AI", Color3.fromRGB(150, 95, 25))

local status = Instance.new("TextLabel")
status.Size = UDim2.new(1, 0, 0, 130)
status.BackgroundTransparency = 1
status.TextColor3 = Color3.fromRGB(200, 200, 200)
status.Font = Enum.Font.SourceSans
status.TextSize = 14
status.TextWrapped = true
status.TextYAlignment = Enum.TextYAlignment.Top
status.Text = "Ready."
status.Parent = gui

local function setStatus(text)
	status.Text = text
	print("[AI Sync] " .. text)
end

local function settings()
	plugin:SetSetting("ai_owner", ownerBox.Text)
	plugin:SetSetting("ai_repo", repoBox.Text)
	plugin:SetSetting("ai_token", tokenBox.Text)
	plugin:SetSetting("ai_branch", branchBox.Text)
	return {
		owner = ownerBox.Text:gsub("%s", ""),
		repo = repoBox.Text:gsub("%s", ""),
		token = tokenBox.Text:gsub("%s", ""),
		branch = (branchBox.Text:gsub("%s", "")) ~= "" and branchBox.Text:gsub("%s", "") or "main",
	}
end

local function gh(s, method, path, body)
	local res = HttpService:RequestAsync({
		Url = "https://api.github.com/repos/" .. s.owner .. "/" .. s.repo .. "/" .. path,
		Method = method,
		Headers = {
			["Authorization"] = "Bearer " .. s.token,
			["Accept"] = "application/vnd.github+json",
			["Content-Type"] = "application/json",
			["X-GitHub-Api-Version"] = "2022-11-28",
		},
		Body = body and HttpService:JSONEncode(body) or nil,
	})
	local decoded = nil
	if res.Body and res.Body ~= "" then
		local ok, d = pcall(function() return HttpService:JSONDecode(res.Body) end)
		if ok then decoded = d end
	end
	return res, decoded
end

local busy = false

sendBtn.MouseButton1Click:Connect(function()
	if busy then return end
	busy = true
	task.spawn(function()
		local s = settings()
		if s.owner == "" or s.repo == "" or s.token == "" then
			setStatus("Fill login, repository and token first.")
			busy = false
			return
		end
		local scripts = collectScripts()
		local sent, failed = 0, 0
		setStatus(("Sending %d scripts..."):format(#scripts))
		ChangeHistoryService:SetWaypoint("AI Sync: before send")
		for _, inst in ipairs(scripts) do
			local repoPath = scriptToRepoPath(inst, PREFIX_DEFAULT)
			local apiPath = "contents/" .. urlPath(repoPath) .. "?ref=" .. s.branch
			local sha = nil
			local getRes, getData = gh(s, "GET", apiPath)
			if getRes.Success and getData then sha = getData.sha end
			local putRes = gh(s, "PUT", "contents/" .. urlPath(repoPath), {
				message = "AI Sync: send " .. repoPath,
				content = base64Encode(inst.Source),
				sha = sha,
				branch = s.branch,
			})
			if putRes.Success then sent = sent + 1 else failed = failed + 1 end
			setStatus(("Sending... ok: %d, errors: %d"):format(sent, failed))
			task.wait()
		end
		setStatus(("DONE. Sent: %d, errors: %d.\nNow write to the AI in chat: 'prover' (check it)."):format(sent, failed))
		busy = false
	end)
end)

getBtn.MouseButton1Click:Connect(function()
	if busy then return end
	busy = true
	task.spawn(function()
		local s = settings()
		if s.owner == "" or s.repo == "" or s.token == "" then
			setStatus("Fill login, repository and token first.")
			busy = false
			return
		end
		setStatus("Downloading list from GitHub...")
		local treeRes, tree = gh(s, "GET", "git/trees/" .. s.branch .. "?recursive=1")
		if not treeRes.Success or not tree or not tree.tree then
			setStatus("ERROR: cannot read repository. Check login/repo/token/branch.")
			busy = false
			return
		end
		ChangeHistoryService:SetWaypoint("AI Sync: before get")
		local updated, notFound = 0, {}
		for _, item in ipairs(tree.tree) do
			if item.type == "blob" and item.path:sub(1, #PREFIX_DEFAULT + 1) == PREFIX_DEFAULT .. "/" then
				local names, className = repoPathToTarget(item.path, PREFIX_DEFAULT)
				if names then
					local target = findOrCreateScript(names, className)
					if target and target:IsA("LuaSourceContainer") then
						local fileRes, fileData = gh(s, "GET", "contents/" .. urlPath(item.path) .. "?ref=" .. s.branch)
						if fileRes.Success and fileData and fileData.content then
							target.Source = base64Decode(fileData.content)
							updated = updated + 1
						end
					else
						table.insert(notFound, item.path)
					end
				end
			end
			task.wait()
		end
		ChangeHistoryService:SetWaypoint("AI Sync: after get")
		local text = ("DONE. Updated scripts: %d."):format(updated)
		if #notFound > 0 then
			text = text .. ("\nNot found in Studio (create them first): %d"):format(#notFound)
		end
		setStatus(text)
		busy = false
	end)
end)

applyBtn.MouseButton1Click:Connect(function()
	if busy then return end
	local text = pasteBox.Text
	if text == "" then
		setStatus("Paste the text from AI first (the whole file).")
		return
	end
	ChangeHistoryService:SetWaypoint("AI Sync: before apply paste")
	local applied, failed = 0, 0
	local currentNames, currentClass, buf = nil, nil, nil
	local function flush()
		if not currentNames then return end
		local target = findOrCreateScript(currentNames, currentClass)
		if target and target:IsA("LuaSourceContainer") then
			target.Source = table.concat(buf, "\n")
			applied = applied + 1
		else
			failed = failed + 1
		end
	end
	for _, line in ipairs(string.split(text, "\n")) do
		local path, cls = line:match("^%-%-%s*@AI%-SCRIPT%s+path=(.+)%s+class=(%a+)%s*$")
		if path then
			flush()
			currentNames = string.split(path, "/")
			currentClass = cls
			buf = {}
		elseif line:match("^%-%-%s*@AI%-END%s*$") then
			flush()
			currentNames, currentClass, buf = nil, nil, nil
		elseif currentNames then
			table.insert(buf, line)
		end
	end
	flush()
	ChangeHistoryService:SetWaypoint("AI Sync: after apply paste")
	if applied == 0 then
		setStatus("Nothing applied. Make sure you pasted the WHOLE file from AI.")
	else
		setStatus(("DONE. Replaced scripts: %d, errors: %d.\nNow click SEND so your friend gets the fix too."):format(applied, failed))
	end
end)

button.Click:Connect(function()
	widget.Enabled = not widget.Enabled
end)
