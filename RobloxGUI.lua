--// Roblox GUI — Lucid Panel v6
--// Lucid Panel v6.0.115
--// Features: Opacity, Hip Height, WalkSpeed Lock, JumpHeight Lock,
--//           Coordinates (view/edit/copy), Noclip, Anti-AFK, AutoClick, Air Walk
--// Execute with any Roblox script executor

-- Script source URL for reload
local SCRIPT_URL = "https://raw.githubusercontent.com/SidDMR/lucid-panel/main/RobloxGUI.lua"
if not game:IsLoaded() then game.Loaded:Wait() end

-- Singleton guard: double clicks/re-execution must not duplicate event loops.
local CoreGui = game:GetService("CoreGui")
local sharedEnvironment = (getgenv and getgenv()) or _G
local existingPanel = CoreGui:FindFirstChild("LucidPanel")
if existingPanel then
    local samePlace = existingPanel:GetAttribute("LucidPlaceId") == game.PlaceId
    local sameJob = existingPanel:GetAttribute("LucidJobId") == game.JobId
    if samePlace and sameJob and not existingPanel:GetAttribute("LucidTeleporting") then
        existingPanel.Enabled = true
        local existingFrame = existingPanel:FindFirstChild("MainFrame")
        if existingFrame then existingFrame.Visible = true end
        warn("[Lucid Panel] Already running; existing panel shown.")
        return
    end
    existingPanel:Destroy()
end
local previousToken = sharedEnvironment.__LUCID_PANEL_ACTIVE
if previousToken then
    local previousGui = previousToken.Gui
    if previousGui and previousGui.Parent and previousToken.PlaceId == game.PlaceId and previousToken.JobId == game.JobId then
        previousGui.Enabled = true
        local previousFrame = previousGui:FindFirstChild("MainFrame")
        if previousFrame then previousFrame.Visible = true end
        warn("[Lucid Panel] Already running; existing panel shown.")
        return
    end
    -- Executor environments can outlive a destroyed GUI or a failed startup.
    -- With no live GUI behind it, the token is stale and must not block a rerun.
    sharedEnvironment.__LUCID_PANEL_ACTIVE = nil
end
local instanceToken = { PlaceId = game.PlaceId, JobId = game.JobId }
sharedEnvironment.__LUCID_PANEL_ACTIVE = instanceToken

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local VirtualUser = game:GetService("VirtualUser")
local VirtualInputManager = game:GetService("VirtualInputManager")
local TeleportService = game:GetService("TeleportService")
local TextChatService = game:GetService("TextChatService")
local Lighting = game:GetService("Lighting")
local HttpService = game:GetService("HttpService")
local LocalPlayer = Players.LocalPlayer
local mouse = LocalPlayer:GetMouse()

-- Own executor-wide connections so reload/close cannot leave old behavior running.
local connections = {}
local cleanupActions = {}
local detachableWindows = {}
local create
local track
local state

local function registerDetachableWindow(window, isPinned, isDetached, setPinned, setDetached, isMinimized, setMinimized)
    local entry={window=window, defaultSize=window.Size, expandedHeight=window.Size.Y.Offset,
        isPinned=isPinned, isDetached=isDetached,
        setPinned=setPinned,setDetached=setDetached,isMinimized=isMinimized,setMinimized=setMinimized}
    state.detachedWindowLayout.restore(entry)
    table.insert(detachableWindows,entry)
    local function fit()
        task.defer(state.fitWindowToViewport,window,true)
    end
    track(window:GetPropertyChangedSignal("Visible"):Connect(fit))
    track(window:GetPropertyChangedSignal("Position"):Connect(function()
        fit()
        state.detachedWindowLayout.scheduleSave()
    end))
    track(window:GetPropertyChangedSignal("Size"):Connect(function()
        if window.Size.Y.Offset>36 then entry.expandedHeight=window.Size.Y.Offset end
        fit()
        state.detachedWindowLayout.scheduleSave()
    end))
    track(window.Parent:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit))
    return entry
end

local function makeResizableWindow(window, minimumWidth, minimumHeight)
    window:SetAttribute("LucidMinimumWidth",minimumWidth)
    window:SetAttribute("LucidMinimumHeight",minimumHeight)
    local handle=create("TextButton",{Name="ResizeHandle",Size=UDim2.new(0,20,0,20),
        Position=UDim2.new(1,-20,1,-20),BackgroundTransparency=1,BorderSizePixel=0,
        Text="",ZIndex=100,Active=true,AutoButtonColor=false,Parent=window})
    for index,length in ipairs({12,6}) do
        local grip=create("Frame",{Size=UDim2.fromOffset(length,2),AnchorPoint=Vector2.new(0.5,0.5),
            Position=UDim2.fromOffset(8+index*3,8+index*3),Rotation=-45,
            BackgroundColor3=Color3.fromRGB(155,135,205),BorderSizePixel=0,ZIndex=101})
        grip:SetAttribute("LucidThemeBackgroundRole","muted")
        if state.themeNewInstance then state.themeNewInstance(grip) end
        grip.Parent=handle
    end
    local resizing=false
    local startPointer=nil
    local startSize=nil
    local startScale=1
    local resizeInput=nil
    handle.InputBegan:Connect(function(input)
        if not resizing and (input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch) then
            resizeInput=input
            startPointer=Vector2.new(input.Position.X,input.Position.Y)
            startSize=Vector2.new(window.Size.X.Offset,window.Size.Y.Offset)
            local scale=window:FindFirstChildOfClass("UIScale")
            startScale=scale and math.max(0.001,scale.Scale) or 1
            resizing=true
        end
    end)
    track(UserInputService.InputChanged:Connect(function(input)
        if resizing and window.Visible and window.Parent and (input==resizeInput
            or (resizeInput.UserInputType==Enum.UserInputType.MouseButton1 and input.UserInputType==Enum.UserInputType.MouseMovement)) then
            local delta=(Vector2.new(input.Position.X,input.Position.Y)-startPointer)/startScale
            local area=window.Parent.AbsoluteSize
            window.Size=UDim2.fromOffset(
                math.clamp(startSize.X+delta.X,minimumWidth,math.max(minimumWidth,area.X-12)),
                math.clamp(startSize.Y+delta.Y,minimumHeight,math.max(minimumHeight,area.Y-12)))
        end
    end))
    track(UserInputService.InputEnded:Connect(function(input)
        if input==resizeInput then
            resizing=false; resizeInput=nil; startPointer=nil; startSize=nil
        end
    end))
    track(UserInputService.WindowFocusReleased:Connect(function() resizing=false; resizeInput=nil end))
    return handle
end

track = function(connection)
    table.insert(connections, connection)
    return connection
end

local function addCleanup(callback)
    table.insert(cleanupActions, callback)
end

-- ============================================================
-- STATE
-- ============================================================
state = {
    walkspeedLocked    = false,
    walkspeedValue     = 16,
    jumpHeightLocked   = false,
    jumpHeightValue    = 7.2,
    noclipEnabled      = false,
    airWalkEnabled     = false,
    airWalkPlatformMode = false,
    characterRecoveryLoopEnabled = false,
    freezeEnabled      = false,
    freezeRoot         = nil,
    freezeWasAnchored  = false,
    antiPushEnabled    = false,
    infJumpEnabled     = false,
    maxZoomLocked      = false,
    maxZoomValue       = 128, -- Roblox default
    antiAfkEnabled     = true,
    antiFlingEnabled   = false,
    antiFlingLinear    = 250,
    antiFlingAngular   = 100,
    antiPushStrength   = "Normal",
    physicsBypass      = false,
    shiftLockEnabled   = false,
    playerLightEnabled = false,
    playerLightRange   = 30,
    playerLightPower   = 5,
    comfortPreset      = "None",
    comfortLocked      = false,
    fullbrightEnabled  = false,
    nightLockEnabled   = false,
    nightClockTime     = 0,
    fogEndLocked       = false,
    fogEndValue        = Lighting.FogEnd,
    antiLagEnabled     = false,
    clickTpEnabled     = true,
    loopGotoEnabled    = false,
    spawnpointEnabled  = false,
    spawnpointDelay    = 0.1,
    flyEnabled         = false,
    flySpeed           = 50,
    freecamEnabled     = false,
    freecamSpeed       = 50,
    mouseUnlockEnabled = false,
    photoModeEnabled   = false,
    noCameraShake      = false,
    cameraShakeStrength = "Strong",
    fovLocked          = false,
    fovValue           = 70,
    autoclickEnabled   = false,
    autoclickInterval  = 0.001, -- 1 ms requested; effective rate is scheduler-limited
    autoclickMode      = "Hybrid",
    autoclickToolOnly  = false, -- legacy profile compatibility
    autoclickAvoidGui  = true,
    espTransparency   = 0.78,
    espMaxDistance    = 5000,
    espHighlightStyle = "Hard",
    specialHighlightColor = "#FFE12D",
    superSpecialHighlightColor = "#FF9BCD",
    exploiterHighlightColor = "#FF7A35",
    highPriorityHighlightColor = "#CD234B",
    unavailableEmoteIds = {},
    namedHighlightsSuppressed = false,
    emoteSpeed        = 1,
    keepEmoteMoving   = true,
    emoteSyncTolerance = 0.05,
    emoteSyncMode     = "Precise",
    emoteSyncDelay    = 0,
    emoteLoopMode     = "Infinite",
    emoteLoopCount    = 3,
    emoteResultLimit  = 30,
    emoteAutoInterval = 8,
    emoteAutoMode     = "Off",
    emoteResumeRespawn = false,
    emoteAutoPlayJoin = false,
    emoteStopOnJump   = false,
    emoteStopOnSit    = false,
    emoteStopOnTool   = false,
    emoteAliases      = {},
    emoteHistory      = {},
    emotePlaylists    = {},
    emoteCollections  = {},
    emoteSpeeds       = {},
    emoteRecentSyncPlayers = {},
    emoteSearchCache = {},
    emoteCustoms     = {},
    customEmoteSpeed = 1,
    customReanimationEnabled = false,
    emoteStateAnimations = {Idle="",Walk="",Run="",Jump="",Fall="",Climb="",Swim=""},
    emoteStateSpeeds = {Idle=1,Walk=1,Run=1,Jump=1,Fall=1,Climb=1,Swim=1},
    emoteStatePresets = {},
    emotePresetEnabled = false,
    emoteClipIds     = {},
    lowPerformanceMode = false,
    fpsCapEnabled      = true,
    fpsCapValue        = 350,
    accentTheme       = "Midnight",
    rendering3dDisabled = false,
    gotoOffsetX       = 3,
    gotoOffsetY       = 1,
    gotoOffsetZ       = 0,
    gotoForwardBackStuds = 1,
    loopGotoDirection = "Right",
    localHeadlessEnabled = false,
    favoriteNames     = {},
    emoteFavorites    = {},
    favoriteCommands = {},
    notificationHistory = {},
    notificationLevel = "All",
    undoStack = {},
    undoBusy = false,
    targetPlayerName = nil,
}

-- Local measurements only: public-list ping is never treated as this client's RTT.
-- One 2 Hz sampler; quick saves at five readings, refined saves at fifteen.
do
    local path="LucidPanel/server_latency_"..tostring(LocalPlayer.UserId)..".json"
    local history={}
    local listeners={}
    local networkSamples,dataSamples={},{}
    local current={}
    local stopped=false
    local started=false
    local startClock=os.clock()
    local lastRecordClock=-math.huge
    local lastSaveClock=-math.huge
    local dirty=false
    local dataItem=nil
    local storageStatus=type(writefile)=="function" and "Not saved yet" or "Session only (file API unavailable)"
    local function finite(value) return type(value)=="number" and value==value and math.abs(value)~=math.huge end
    local function validPing(value) return finite(value) and value>0 and value<=60000 end
    local function key(place,job) return tostring(place)..":"..job end
    local function sanitizeMetric(metric)
        if type(metric)~="table" or not validPing(metric.median) or not validPing(metric.peak)
            or metric.peak<metric.median or not finite(metric.count) or metric.count%1~=0
            or metric.count<5 or metric.count>15 then return nil end
        return {median=metric.median,peak=metric.peak,count=metric.count}
    end
    local function accept(record)
        if type(record)~="table" or not finite(record.placeId) or record.placeId<=0
            or type(record.jobId)~="string" or #record.jobId==0 or #record.jobId>128
            or not finite(record.measuredAt) or record.measuredAt>os.time()+60
            or os.time()-record.measuredAt>7*86400 then return end
        local network,data=sanitizeMetric(record.network),sanitizeMetric(record.data)
        if not network and not data then return end
        history[key(record.placeId,record.jobId)]={placeId=record.placeId,jobId=record.jobId,
            measuredAt=record.measuredAt,network=network,data=data,
            playing=finite(record.playing) and math.clamp(math.floor(record.playing),0,1000) or nil,
            maxPlayers=finite(record.maxPlayers) and math.clamp(math.floor(record.maxPlayers),1,1000) or nil}
    end
    local memory=sharedEnvironment.__LUCID_LATENCY_HISTORY_V1
    if type(memory)=="table" and memory.userId==LocalPlayer.UserId and type(memory.records)=="table" then
        for _,record in pairs(memory.records) do accept(record) end
        storageStatus="History retained in this executor session"
    elseif type(readfile)=="function" then
        local ok,saved=pcall(function() return HttpService:JSONDecode(readfile(path)) end)
        if ok and type(saved)=="table" and saved.version==1 and type(saved.records)=="table" then
            for _,record in pairs(saved.records) do accept(record) end
            storageStatus=type(writefile)=="function" and "Loaded local history" or "Loaded history; new readings are session only"
        end
    end
    sharedEnvironment.__LUCID_LATENCY_HISTORY_V1={userId=LocalPlayer.UserId,records=history}
    local function prune()
        local records={}
        for id,record in pairs(history) do
            if os.time()-record.measuredAt>7*86400 then history[id]=nil
            else table.insert(records,{id=id,at=record.measuredAt}) end
        end
        table.sort(records,function(a,b) return a.at>b.at end)
        for i=201,#records do history[records[i].id]=nil end
    end
    prune()
    local function save()
        if not dirty or type(writefile)~="function" then return end
        lastSaveClock=os.clock()
        local ok,message=pcall(function()
            if type(makefolder)=="function" and (not isfolder or not isfolder("LucidPanel")) then makefolder("LucidPanel") end
            local encoded=HttpService:JSONEncode({version=1,records=history})
            writefile(path,encoded)
            if type(readfile)=="function" then
                if readfile(path)~=encoded then error("read-back mismatch") end
                storageStatus="Saved locally and verified"
            else storageStatus="Written locally (verification unavailable)" end
        end)
        if ok then dirty=false; current.persisted=true
        else storageStatus="Session history only; save failed: "..tostring(message):sub(1,70) end
    end
    local function summarize(samples)
        while #samples>0 and os.clock()-samples[1].at>20 do table.remove(samples,1) end
        if #samples==0 then return nil end
        local sorted={}
        for _,sample in ipairs(samples) do table.insert(sorted,sample.value) end
        table.sort(sorted)
        local count=#sorted
        local median=count%2==1 and sorted[(count+1)/2] or (sorted[count/2]+sorted[count/2+1])/2
        return {median=median,peak=sorted[count],count=count}
    end
    local function append(samples,value)
        if validPing(value) then
            table.insert(samples,{value=value,at=os.clock()})
            while #samples>15 do table.remove(samples,1) end
        end
    end
    local function sample()
        local ok,network=pcall(function() return LocalPlayer:GetNetworkPing()*1000 end)
        current.network=ok and validPing(network) and network or nil
        if not dataItem then pcall(function() dataItem=game:GetService("Stats").Network.ServerStatsItem["Data Ping"] end) end
        local dataOk,data=pcall(function() return dataItem and dataItem:GetValue() end)
        current.data=dataOk and validPing(data) and data or nil
        if not dataOk then dataItem=nil end
        current.warming=os.clock()-startClock<2
        if not current.warming then
            append(networkSamples,current.network); append(dataSamples,current.data)
        end
        current.networkWindow=summarize(networkSamples); current.dataWindow=summarize(dataSamples)
        local updated=false
        if not current.warming and type(game.JobId)=="string" and game.JobId~="" then
            local networkWindow=current.network and current.networkWindow
            local dataWindow=current.data and current.dataWindow
            networkWindow=networkWindow and networkWindow.count>=5 and networkWindow or nil
            dataWindow=dataWindow and dataWindow.count>=5 and dataWindow or nil
            local previous=history[key(game.PlaceId,game.JobId)]
            local function improved(window,old)
                return window and (not old or (old.count<15 and window.count==15))
            end
            local upgrade=previous and (improved(networkWindow,previous.network) or improved(dataWindow,previous.data))
            if (networkWindow or dataWindow) and (os.clock()-lastRecordClock>=30 or upgrade) then
                local count,capacity
                pcall(function() count=#Players:GetPlayers(); capacity=Players.MaxPlayers end)
                history[key(game.PlaceId,game.JobId)]={placeId=game.PlaceId,jobId=game.JobId,measuredAt=os.time(),
                    network=networkWindow,data=dataWindow,playing=count,maxPlayers=capacity}
                lastRecordClock=os.clock(); dirty=true; updated=true; prune()
                current.recorded=true; current.persisted=false
                -- First quick record and quality upgrades reach disk immediately.
                -- Ordinary refreshes retain the existing write throttle.
                if lastSaveClock==-math.huge or upgrade then save() end
            end
        end
        if dirty and os.clock()-lastSaveClock>=60 then save() end
        for callback in pairs(listeners) do pcall(callback,updated) end
    end
    local function age(record) return math.max(0,os.time()-record.measuredAt) end
    local function ms(value) return validPing(value) and (tostring(math.floor(value+0.5)).." ms") or "--" end
    state.latencyApi={
        current=function() return current end,
        get=function(place,job) return history[key(place,job)] end,
        records=function(place)
            local result={}; for _,record in pairs(history) do if record.placeId==place then table.insert(result,record) end end
            table.sort(result,function(a,b) return a.measuredAt>b.measuredAt end); return result
        end,
        fresh=function(record) return type(record)=="table" and age(record)<=1800 end,
        score=function(record) local metric=record and (record.data or record.network); return metric and metric.median end,
        quality=function(record)
            local metric=record and (record.data or record.network)
            return metric and (metric.count<15 and "Quick" or "Full") or "Unmeasured"
        end,
        age=function(record)
            local seconds=age(record)
            if seconds<60 then return "just now" elseif seconds<3600 then return math.floor(seconds/60).."m ago"
            elseif seconds<86400 then return math.floor(seconds/3600).."h ago" end
            return math.floor(seconds/86400).."d ago"
        end,
        ms=ms,
        status=function() return storageStatus end,
        subscribe=function(callback) listeners[callback]=true; return function() listeners[callback]=nil end end,
        save=save,
        report=function()
            local lines={"Lucid latency measurements (local only)","Network: "..ms(current.network).." | Data: "..ms(current.data),
                "History: "..storageStatus,"Quick save: 5 readings after 2s settling (~4s total); full: 15 readings (~9s).",
                "Quick readings are provisional. Recheck after changing network/VPN.",
                "Data includes replication delays. Public-list ping is NOT your ping."}
            for _,record in ipairs(state.latencyApi.records(game.PlaceId)) do
                table.insert(lines,record.jobId.." | net "..ms(record.network and record.network.median)
                    .." | data "..ms(record.data and record.data.median).." | peak data "..ms(record.data and record.data.peak)
                    .." | "..state.latencyApi.quality(record).." ("..(record.data or record.network).count.." samples) | "..state.latencyApi.age(record))
                if #lines>=30 then break end
            end
            return table.concat(lines,"\n")
        end,
        start=function()
            if started then return end; started=true
            task.spawn(function() while not stopped do sample(); task.wait(0.5) end end)
        end,
    }
    addCleanup(function() stopped=true; save(); table.clear(listeners) end)
end

function state.pushUndo(label,callback)
    if state.undoBusy or type(callback)~="function" then return end
    table.insert(state.undoStack,1,{label=tostring(label or "Change"),callback=callback})
    while #state.undoStack>20 do table.remove(state.undoStack) end
end
function state.undoLast()
    local entry=table.remove(state.undoStack,1)
    if not entry then return false,"Nothing to undo" end
    state.undoBusy=true
    local ok,err=pcall(entry.callback)
    state.undoBusy=false
    return ok,ok and ("Undid: "..entry.label) or tostring(err)
end

-- ============================================================
-- UTILITY: create Instance with properties
-- ============================================================
state.windowSafeTop=function(parent)
    if not parent:IsA("ScreenGui") or parent.ScreenInsets~=Enum.ScreenInsets.CoreUISafeInsets then return 0 end
    local guiService=game:GetService("GuiService")
    local device=guiService:GetInsetArea(Enum.ScreenInsets.DeviceSafeInsets)
    local core=guiService:GetInsetArea(Enum.ScreenInsets.CoreUISafeInsets)
    return math.min(0,device.Min.Y-core.Min.Y)
end

state.fitWindowToViewport=function(window, scaleToFit)
    local parent=window.Parent
    if not parent or not window.Visible then return end
    local area=parent.AbsoluteSize
    if area.X<=0 or area.Y<=0 then return end
    local top=state.windowSafeTop(parent)
    local size,position,anchor=window.Size,window.Position,window.AnchorPoint
    local width=size.X.Scale*area.X+size.X.Offset
    local height=size.Y.Scale*area.Y+size.Y.Offset
    local scale=window:FindFirstChildOfClass("UIScale")
    if scaleToFit and width>0 and height>0 then
        local factor=math.min(1,math.max(1,area.X-12)/width,math.max(1,area.Y-top-12)/height)
        if scale then scale.Scale=factor
        elseif factor<1 then scale=create("UIScale",{Scale=factor,Parent=window}) end
    end
    local factor=scale and scale.Scale or 1
    width,height=width*factor,height*factor
    local x=position.X.Scale*area.X+position.X.Offset-width*anchor.X
    local y=position.Y.Scale*area.Y+position.Y.Offset-height*anchor.Y
    local fitX=math.clamp(x,0,math.max(0,area.X-width))
    local fitY=math.clamp(y,top,math.max(top,area.Y-height))
    if math.abs(fitX-x)>0.01 or math.abs(fitY-y)>0.01 then
        window.Position=UDim2.new(position.X.Scale,position.X.Offset+fitX-x,
            position.Y.Scale,position.Y.Offset+fitY-y)
    end
end

state.detachedWindowLayout=(function()
    local path="LucidPanel/detached_windows.json"
    local layoutKeys={"xScale","xOffset","yScale","yOffset","width","height"}
    local savedLayouts
    local lastChange=0
    local queued,closed=false,false
    local saveDelay=0.4

    local function isFinite(value)
        return type(value)=="number" and value==value and math.abs(value)<math.huge
    end
    local function hasPosition(layout)
        return isFinite(layout.xScale) and isFinite(layout.xOffset)
            and isFinite(layout.yScale) and isFinite(layout.yOffset)
    end
    local function hasSize(layout)
        return isFinite(layout.width) and isFinite(layout.height) and layout.width>0 and layout.height>0
    end
    local function read()
        if savedLayouts then return savedLayouts end
        savedLayouts={}
        if not readfile then return savedLayouts end
        local ok,data=pcall(function() return HttpService:JSONDecode(readfile(path)) end)
        if ok and type(data)=="table" and type(data.windows)=="table" then
            for name,layout in pairs(data.windows) do
                if type(name)=="string" and type(layout)=="table" and hasPosition(layout) and hasSize(layout) then
                    savedLayouts[name]=layout
                end
            end
        end
        return savedLayouts
    end
    local function capture(entry)
        local position,size=entry.window.Position,entry.window.Size
        return {xScale=position.X.Scale,xOffset=position.X.Offset,
            yScale=position.Y.Scale,yOffset=position.Y.Offset,width=size.X.Offset,
            height=size.Y.Offset>36 and size.Y.Offset or entry.expandedHeight}
    end
    local function apply(entry,layout)
        local window=entry.window
        if hasPosition(layout) then
            window.Position=UDim2.new(layout.xScale,layout.xOffset,layout.yScale,layout.yOffset)
        end
        if hasSize(layout) then
            local minWidth=window:GetAttribute("LucidMinimumWidth") or entry.defaultSize.X.Offset
            local minHeight=window:GetAttribute("LucidMinimumHeight") or entry.defaultSize.Y.Offset
            local height=layout.height<=36 and entry.defaultSize.Y.Offset or layout.height
            entry.expandedHeight=math.max(minHeight,height)
            window.Size=UDim2.fromOffset(math.max(minWidth,layout.width),
                window.Size.Y.Offset<=36 and window.Size.Y.Offset or entry.expandedHeight)
        end
    end
    local function flush()
        if not writefile then return end
        local layouts=table.clone(read())
        local changed={}
        for _,entry in ipairs(detachableWindows) do
            local layout=capture(entry)
            for _,key in ipairs(layoutKeys) do
                if layout[key]~=entry.layoutBaseline[key] then
                    layouts[entry.window.Name]=layout
                    changed[entry]=layout
                    break
                end
            end
        end
        if next(changed)==nil then return end
        pcall(function() if makefolder and (not isfolder or not isfolder("LucidPanel")) then makefolder("LucidPanel") end end)
        local ok=pcall(function() writefile(path,HttpService:JSONEncode({windows=layouts})) end)
        if ok then
            savedLayouts=layouts
            for entry,layout in pairs(changed) do entry.layoutBaseline=layout end
        end
    end
    local function saveWhenSettled()
        if closed then return end
        local remaining=saveDelay-(os.clock()-lastChange)
        if remaining>0 then
            task.delay(remaining,saveWhenSettled)
            return
        end
        queued=false
        flush()
    end
    return {
        restore=function(entry)
            local layout=read()[entry.window.Name]
            if layout then apply(entry,layout) end
            entry.layoutBaseline=capture(entry)
        end,
        apply=apply,
        hasSaved=function(name) return read()[name]~=nil end,
        scheduleSave=function()
            if closed or not writefile then return end
            lastChange=os.clock()
            if queued then return end
            queued=true
            task.delay(saveDelay,saveWhenSettled)
        end,
        close=function()
            if closed then return end
            closed=true
            flush()
        end,
    }
end)()

create = function(className, props)
    local inst = Instance.new(className)
    for k, v in pairs(props) do
        if k ~= "Parent" then
            inst[k] = v
        end
    end
    -- A fixed single-line caption should stay within its control even when its
    -- text is replaced later. Wrapped reports and editable fields keep their layout.
    if (className=="TextLabel" or className=="TextButton") and props.TextTruncate==nil
        and not inst.TextWrapped and not inst.TextScaled
        and inst.AutomaticSize~=Enum.AutomaticSize.X and inst.AutomaticSize~=Enum.AutomaticSize.XY then
        inst.TextTruncate=Enum.TextTruncate.AtEnd
    end
    if props.Parent then
        inst.Parent = props.Parent
    end
    if state.themeNewInstance then pcall(state.themeNewInstance,inst) end
    return inst
end

-- ============================================================
-- SCREEN GUI
-- ============================================================
local screenGui = create("ScreenGui", {
    Name            = "LucidPanel",
    ResetOnSpawn    = false,
    ZIndexBehavior  = Enum.ZIndexBehavior.Sibling,
    Parent          = game:GetService("CoreGui"),
})
instanceToken.Gui = screenGui
screenGui:SetAttribute("LucidPlaceId", game.PlaceId)
screenGui:SetAttribute("LucidJobId", game.JobId)
track(LocalPlayer.OnTeleport:Connect(function(teleportState)
    if teleportState == Enum.TeleportState.Started then
        state.latencyApi.save()
        screenGui:SetAttribute("LucidTeleporting", true)
    end
end))
state.latencyApi.start()

local notificationHost=create("Frame",{Name="LucidNotifications",Size=UDim2.new(0,280,1,-20),
    Position=UDim2.new(1,-290,0,10),BackgroundTransparency=1,ZIndex=200,Parent=screenGui})
create("UIListLayout",{VerticalAlignment=Enum.VerticalAlignment.Bottom,HorizontalAlignment=Enum.HorizontalAlignment.Right,
    SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,6),Parent=notificationHost})
local notificationOrder=0
local function notifyLucid(title,message,color,importance)
    local historyEntry={time=os.date and os.date("%H:%M:%S") or "",title=tostring(title),message=tostring(message),
        color=color,importance=importance or "normal"}
    table.insert(state.notificationHistory,1,historyEntry)
    while #state.notificationHistory>60 do table.remove(state.notificationHistory) end
    if state.refreshNotificationHistory then task.defer(state.refreshNotificationHistory) end
    local level=state.notificationLevel or "All"
    if level=="Off" then return end
    if level=="Errors" and historyEntry.importance~="error" then return end
    if level=="Important" and historyEntry.importance=="normal" then return end
    notificationOrder=notificationOrder+1
    local notice=create("Frame",{Size=UDim2.new(1,0,0,54),BackgroundColor3=Color3.fromRGB(30,27,42),
        BackgroundTransparency=0.08,BorderSizePixel=0,LayoutOrder=notificationOrder,ZIndex=201,Parent=notificationHost})
    create("UICorner",{CornerRadius=UDim.new(0,7),Parent=notice})
    create("UIStroke",{Color=color or Color3.fromRGB(105,80,175),Thickness=1,Parent=notice})
    create("TextLabel",{Size=UDim2.new(1,-12,0,20),Position=UDim2.new(0,6,0,4),BackgroundTransparency=1,
        Text=tostring(title),TextColor3=color or Color3.fromRGB(205,190,250),TextSize=11,Font=Enum.Font.GothamBold,
        TextXAlignment=Enum.TextXAlignment.Left,ZIndex=202,Parent=notice})
    create("TextLabel",{Size=UDim2.new(1,-12,0,24),Position=UDim2.new(0,6,0,25),BackgroundTransparency=1,
        Text=tostring(message),TextWrapped=true,TextColor3=Color3.fromRGB(225,220,235),TextSize=10,Font=Enum.Font.Gotham,
        TextXAlignment=Enum.TextXAlignment.Left,TextYAlignment=Enum.TextYAlignment.Top,ZIndex=202,Parent=notice})
    task.delay(3.5,function() if notice.Parent then notice:Destroy() end end)
end
-- ============================================================
-- SCROLLING MAIN FRAME  (taller content now needs scroll)
-- ============================================================
local mainFrame = create("Frame", {
    Name                   = "MainFrame",
    Size                   = UDim2.new(0, 310, 0, 520),
    Position               = UDim2.new(0.5, -155, 0.5, -260),
    BackgroundColor3       = Color3.fromRGB(22, 22, 30),
    BackgroundTransparency = 0.1,
    BorderSizePixel        = 0,
    Active                 = true,
    Draggable              = false,
    ClipsDescendants       = true,
    Parent                 = screenGui,
})

create("UICorner", { CornerRadius = UDim.new(0, 10), Parent = mainFrame })

-- Fit the fixed-size panel on smaller phone/tablet viewports.
local panelScale = create("UIScale", { Scale = 1, Parent = mainFrame })
local function panelLayoutScale(object)
    local window=object
    while window.Parent and window.Parent~=screenGui do window=window.Parent end
    local scale=window:FindFirstChildOfClass("UIScale")
    return scale and math.max(0.001,scale.Scale) or 1
end
local function updatePanelScale()
    local camera = workspace.CurrentCamera
    if not camera then return end
    local viewport = camera.ViewportSize
    local panelWidth=math.max(1,mainFrame.Size.X.Offset)
    local panelHeight=math.max(1,mainFrame.Size.Y.Offset)
    panelScale.Scale = math.min(1, viewport.X / (panelWidth+30), viewport.Y / (panelHeight+30))
    task.defer(state.fitWindowToViewport,mainFrame,false)
end
updatePanelScale()
if workspace.CurrentCamera then
    track(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updatePanelScale))
end

local mainStroke = create("UIStroke", {
    Color        = Color3.fromRGB(90, 60, 180),
    Thickness    = 1.5,
    Transparency = 0.3,
    Parent       = mainFrame,
})

-- ============================================================
-- TITLE BAR
-- ============================================================
local titleBar = create("Frame", {
    Name                   = "TitleBar",
    Size                   = UDim2.new(1, 0, 0, 36),
    BackgroundColor3       = Color3.fromRGB(30, 28, 44),
    BackgroundTransparency = 0.3,
    BorderSizePixel        = 0,
    Parent                 = mainFrame,
})
create("UICorner", { CornerRadius = UDim.new(0, 10), Parent = titleBar })

-- Title-bar-only dragging works on both mouse and touch.
local draggingPanel = false
local dragStart
local panelStart
titleBar.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
        draggingPanel = true
        dragStart = input.Position
        panelStart = mainFrame.Position
    end
end)
track(UserInputService.InputChanged:Connect(function(input)
    if draggingPanel and (input.UserInputType == Enum.UserInputType.MouseMovement
        or input.UserInputType == Enum.UserInputType.Touch) then
        local delta = input.Position - dragStart
        mainFrame.Position = UDim2.new(
            panelStart.X.Scale, panelStart.X.Offset + delta.X,
            panelStart.Y.Scale, panelStart.Y.Offset + delta.Y
        )
    end
end))
track(UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
        draggingPanel = false
    end
end))

state.mainTitle=create("TextLabel", {
    Size                   = UDim2.new(1, -110, 1, 0),
    Position               = UDim2.new(0, 10, 0, 0),
    BackgroundTransparency = 1,
    Text                   = "LUCID PANEL  •  v6.0.115",
    TextColor3             = Color3.fromRGB(200, 180, 255),
    TextSize               = 12,
    Font                   = Enum.Font.GothamBold,
    TextXAlignment         = Enum.TextXAlignment.Left,
    Parent                 = titleBar,
})

-- Minimize button
local minimized = false
local minimizeBtn = create("TextButton", {
    Size = UDim2.new(0, 28, 0, 28), Position = UDim2.new(1, -96, 0, 4),
    BackgroundColor3 = Color3.fromRGB(85, 75, 120), BackgroundTransparency = 0.35,
    Text = "-", TextColor3 = Color3.fromRGB(255, 255, 255), TextSize = 17,
    Font = Enum.Font.GothamBold, BorderSizePixel = 0, Parent = titleBar,
})
create("UICorner", { CornerRadius = UDim.new(0, 6), Parent = minimizeBtn })

-- Reload button (green R)
local reloadBtn = create("TextButton", {
    Size                   = UDim2.new(0, 28, 0, 28),
    Position               = UDim2.new(1, -64, 0, 4),
    BackgroundColor3       = Color3.fromRGB(50, 170, 80),
    BackgroundTransparency = 0.5,
    Text                   = "R",
    TextColor3             = Color3.fromRGB(255, 255, 255),
    TextSize               = 16,
    Font                   = Enum.Font.GothamBold,
    BorderSizePixel        = 0,
    Parent                 = titleBar,
})
create("UICorner", { CornerRadius = UDim.new(0, 6), Parent = reloadBtn })
reloadBtn.MouseButton1Click:Connect(function()
    state.detachedWindowLayout.close()
    screenGui:Destroy()
    task.defer(function()
        loadstring(game:HttpGet(SCRIPT_URL))()
    end)
end)

-- Close button (red X)
local closeBtn = create("TextButton", {
    Size                   = UDim2.new(0, 28, 0, 28),
    Position               = UDim2.new(1, -32, 0, 4),
    BackgroundColor3       = Color3.fromRGB(200, 60, 60),
    BackgroundTransparency = 0.5,
    Text                   = "X",
    TextColor3             = Color3.fromRGB(255, 255, 255),
    TextSize               = 14,
    Font                   = Enum.Font.GothamBold,
    BorderSizePixel        = 0,
    Parent                 = titleBar,
})
create("UICorner", { CornerRadius = UDim.new(0, 6), Parent = closeBtn })
state.unloadLucid=function()
    state.detachedWindowLayout.close()
    screenGui:Destroy()
end
closeBtn.MouseButton1Click:Connect(state.unloadLucid)

-- ============================================================
-- CONTENT CONTAINER (ScrollingFrame for more sections)
-- ============================================================
local content = create("ScrollingFrame", {
    Name                      = "Content",
    Size                      = UDim2.new(1, -20, 1, -62),
    Position                  = UDim2.new(0, 10, 0, 40),
    BackgroundTransparency    = 1,
    BorderSizePixel           = 0,
    ScrollBarThickness        = 4,
    ScrollingDirection        = Enum.ScrollingDirection.Y,
    VerticalScrollBarInset    = Enum.ScrollBarInset.Always,
    ScrollBarImageColor3      = Color3.fromRGB(90, 60, 180),
    CanvasSize                = UDim2.new(0, 0, 0, 0), -- auto-sized below
    AutomaticCanvasSize       = Enum.AutomaticSize.Y,
    Parent                    = mainFrame,
})
local mainExpandedSize=mainFrame.Size
local mainResizeHandle=makeResizableWindow(mainFrame,270,180)
track(mainFrame:GetPropertyChangedSignal("Visible"):Connect(function()
    task.defer(state.fitWindowToViewport,mainFrame,false)
end))
track(mainFrame:GetPropertyChangedSignal("Position"):Connect(function()
    task.defer(state.fitWindowToViewport,mainFrame,false)
end))
track(mainFrame:GetPropertyChangedSignal("Size"):Connect(function()
    if not minimized then mainExpandedSize=mainFrame.Size end
    updatePanelScale()
end))
minimizeBtn.MouseButton1Click:Connect(function()
    minimized = not minimized
    content.Visible = not minimized
    mainResizeHandle.Visible=not minimized
    mainFrame.Size = minimized and UDim2.new(0, mainExpandedSize.X.Offset, 0, 36) or mainExpandedSize
    minimizeBtn.Text = minimized and "+" or "-"
end)

create("UIListLayout", {
    SortOrder = Enum.SortOrder.LayoutOrder,
    Padding   = UDim.new(0, 8),
    Parent    = content,
})

-- Collapsible top-level categories. Controls can select a category even when
-- their implementation appears later in this file.
local categories = {}
local categoryMeta = {}
local currentSection = content

local function createCategory(name, order, openByDefault)
    local wrapper = create("Frame", {
        Name = name .. "Category",
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        LayoutOrder = order,
        Parent = content,
    })
    local list = create("UIListLayout", {
        SortOrder = Enum.SortOrder.LayoutOrder,
        Padding = UDim.new(0, 7),
        Parent = wrapper,
    })
    local headerRow = create("Frame", {
        Size = UDim2.new(1, 0, 0, 32),
        BackgroundColor3 = Color3.fromRGB(38, 34, 56),
        BorderSizePixel = 0,
        LayoutOrder = 0,
        Parent = wrapper,
    })
    create("UICorner", { CornerRadius = UDim.new(0, 7), Parent = headerRow })
    local header = create("TextButton", {
        Size = UDim2.new(1, -34, 1, 0),
        BackgroundTransparency = 1,
        TextColor3 = Color3.fromRGB(205, 190, 255),
        TextSize = 14,
        Font = Enum.Font.GothamBold,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = headerRow,
    })
    create("UIPadding", { PaddingLeft = UDim.new(0, 10), Parent = header })
    local body = create("Frame", {
        Name = "Body",
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        Visible = openByDefault,
        LayoutOrder = 1,
        Parent = wrapper,
    })
    create("UIListLayout", {
        SortOrder = Enum.SortOrder.LayoutOrder,
        Padding = UDim.new(0, 7),
        Parent = body,
    })
    local open = openByDefault
    local detached = false
    local pinned = false

    -- Huzuni-style modular category window. The original body is reparented,
    -- so controls retain their state and connections instead of being cloned.
    local detachButton = create("TextButton", {
        Size=UDim2.new(0,26,0,24), Position=UDim2.new(1,-30,0,4),
        BackgroundColor3=Color3.fromRGB(62,52,88), BorderSizePixel=0,
        Text="D", TextColor3=Color3.fromRGB(215,200,245), TextSize=10,
        Font=Enum.Font.GothamBold, ZIndex=5, Parent=headerRow,
    })
    create("UICorner", { CornerRadius=UDim.new(0,5), Parent=detachButton })
    local dock = create("Frame", {
        Name="Lucid"..name:gsub("[^%w]","").."Window",
        Size=UDim2.new(0,285,0,340),
        Position=UDim2.new(0.5,-460+((order%4)*36),0.5,-170+((order%5)*24)),
        BackgroundColor3=Color3.fromRGB(24,22,34), BackgroundTransparency=0.12,
        BorderSizePixel=0, Active=true, Draggable=false, Visible=false, Parent=screenGui,
    })
    create("UICorner", { CornerRadius=UDim.new(0,9), Parent=dock })
    create("UIStroke", { Color=Color3.fromRGB(115,85,190), Thickness=1.3, Parent=dock })
    local dockTitle=create("TextLabel", {
        Size=UDim2.new(1,-116,0,34), Position=UDim2.new(0,10,0,0), BackgroundTransparency=1,
        Text=name, TextColor3=Color3.fromRGB(210,190,255), TextSize=13,TextScaled=true,
        Font=Enum.Font.GothamBold, TextXAlignment=Enum.TextXAlignment.Left, Parent=dock,
    })
    create("UITextSizeConstraint",{MaxTextSize=13,Parent=dockTitle})
    do
        dockTitle.Active=true
        local dragInput,startPosition,startWindow=nil,nil,nil
        dockTitle.InputBegan:Connect(function(input)
            if not dragInput and (input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch) then
                dragInput=input; startPosition=input.Position; startWindow=dock.Position
            end
        end)
        track(UserInputService.InputChanged:Connect(function(input)
            if dragInput and dock.Visible and ((dragInput.UserInputType==Enum.UserInputType.MouseButton1 and input.UserInputType==Enum.UserInputType.MouseMovement) or input==dragInput) then
                local delta=input.Position-startPosition
                dock.Position=UDim2.new(startWindow.X.Scale,startWindow.X.Offset+delta.X,startWindow.Y.Scale,startWindow.Y.Offset+delta.Y)
            end
        end))
        track(UserInputService.InputEnded:Connect(function(input) if input==dragInput then dragInput=nil end end))
        track(UserInputService.WindowFocusReleased:Connect(function() dragInput=nil end))
    end
    local pinButton=create("TextButton", {
        Size=UDim2.new(0,34,0,26), Position=UDim2.new(1,-106,0,4),
        BackgroundColor3=Color3.fromRGB(65,58,85), BorderSizePixel=0, Text="Pin",
        TextColor3=Color3.fromRGB(225,215,235), TextSize=9, Font=Enum.Font.GothamSemibold,
        Parent=dock,
    })
    local attachButton=create("TextButton", {
        Size=UDim2.new(0,28,0,26), Position=UDim2.new(1,-32,0,4),
        BackgroundColor3=Color3.fromRGB(105,65,75), BorderSizePixel=0, Text="X",
        TextColor3=Color3.new(1,1,1), TextSize=11, Font=Enum.Font.GothamBold, Parent=dock,
    })
    local collapseDockButton=create("TextButton",{Size=UDim2.new(0,28,0,26),Position=UDim2.new(1,-68,0,4),
        BackgroundColor3=Color3.fromRGB(65,58,85),BorderSizePixel=0,Text="-",TextColor3=Color3.new(1,1,1),
        TextSize=14,Font=Enum.Font.GothamBold,Parent=dock})
    create("UICorner", { CornerRadius=UDim.new(0,6), Parent=pinButton })
    create("UICorner", { CornerRadius=UDim.new(0,6), Parent=attachButton })
    create("UICorner", { CornerRadius=UDim.new(0,6), Parent=collapseDockButton })
    local dockContent=create("ScrollingFrame", {
        Size=UDim2.new(1,-16,1,-60), Position=UDim2.new(0,8,0,38),
        BackgroundTransparency=1, BorderSizePixel=0, ScrollBarThickness=3,
        ScrollingDirection=Enum.ScrollingDirection.Y,VerticalScrollBarInset=Enum.ScrollBarInset.Always,
        AutomaticCanvasSize=Enum.AutomaticSize.Y, CanvasSize=UDim2.new(), Parent=dock,
    })
    local dockResize=makeResizableWindow(dock,220,120)

    local function refresh()
        header.Text = detached and ("[]  "..name) or ((open and "v  " or ">  ") .. name)
        body.Visible = detached or open
    end
    header.MouseButton1Click:Connect(function()
        if detached then dock.Visible=true; return end
        open = not open
        refresh()
    end)
    local function setDetached(value)
        detached=value
        if detached then
            body.Parent=dockContent
            body.Visible=true
            dock.Visible=true
        else
            body.Parent=wrapper
            body.LayoutOrder=1
            dock.Visible=false
        end
        refresh()
    end
    detachButton.MouseButton1Click:Connect(function() setDetached(not detached) end)
    attachButton.MouseButton1Click:Connect(function()
        open=false
        setDetached(false)
    end)
    local function setPinned(value)
        pinned=value==true
        pinButton.Text=pinned and "ON" or "Pin"
        pinButton.BackgroundColor3=pinned and Color3.fromRGB(150,115,45) or Color3.fromRGB(65,58,85)
    end
    pinButton.MouseButton1Click:Connect(function() setPinned(not pinned) end)
    local dockExpanded=true
    local layoutEntry
    local function setMinimized(value)
        if value==not dockExpanded then return end
        if value then layoutEntry.expandedHeight=dock.Size.Y.Offset end
        dockExpanded=not value
        dockContent.Visible=dockExpanded
        dockResize.Visible=dockExpanded
        dock.Size=UDim2.fromOffset(dock.Size.X.Offset,dockExpanded and layoutEntry.expandedHeight or 34)
        collapseDockButton.Text=dockExpanded and "-" or "+"
    end
    collapseDockButton.MouseButton1Click:Connect(function() setMinimized(dockExpanded) end)
    layoutEntry=registerDetachableWindow(dock,function() return pinned end,function() return detached end,setPinned,setDetached,
        function() return not dockExpanded end,setMinimized)
    addCleanup(function() if dock.Parent then setDetached(false) end end)
    refresh()
    categories[name] = body
    categoryMeta[name] = {
        wrapper = wrapper,
        body = body,
        header = header,
        dock = dock,
        revealDock = function()
            setMinimized(false)
            dock.Visible=true
        end,
        setDetached = setDetached,
        setPinned = setPinned,
        isOpen = function() return open end,
        setOpen = function(value)
            open = value
            refresh()
        end,
    }
end

createCategory("Home", -1, true)
createCategory("Favorites", 0, false)
createCategory("Player", 1, false)
createCategory("Teleport & Coordinates", 2, false)
createCategory("Automation", 3, false)
createCategory("Servers", 4, false)
createCategory("Lighting", 5, false)
createCategory("Camera", 6, false)
createCategory("Waypoints", 7, false)
createCategory("Emotes", 8, false)
createCategory("Misc", 9, false)
if game.PlaceId==136070094363960 then createCategory("Scary Worm Tower 3", 10, false) end
createCategory("Diagnostics", 11, false)
createCategory("Interface", 12, false)
createCategory("Player ESP", 13, false)
createCategory("Hitbox Extender", 14, false)

state.mainNavigation={active="Home",groups={
    Home={Home=true,Favorites=true},
    Player={Player=true,Camera=true,["Player ESP"]=true,["Hitbox Extender"]=true},
    World={["Teleport & Coordinates"]=true,Waypoints=true,Lighting=true,Servers=true},
    Tools={Automation=true,Emotes=true,Misc=true,["Scary Worm Tower 3"]=true},
    Settings={Interface=true,Diagnostics=true},
},categoryGroup={}}
for group,names in pairs(state.mainNavigation.groups) do for name in pairs(names) do state.mainNavigation.categoryGroup[name]=group end end
state.mainNavigation.row=create("Frame",{Size=UDim2.new(1,0,0,30),BackgroundTransparency=1,LayoutOrder=-30,Parent=content})
state.mainNavigation.buttons={}
for index,name in ipairs({"Home","Player","World","Tools","Settings"}) do
    local button=create("TextButton",{Size=UDim2.new(0.19,0,0,27),Position=UDim2.new((index-1)*0.2025,0,0,0),
        BackgroundColor3=Color3.fromRGB(48,43,65),BorderSizePixel=0,Text=name,TextColor3=Color3.fromRGB(220,210,235),
        TextSize=9,Font=Enum.Font.GothamSemibold,Parent=state.mainNavigation.row})
    create("UICorner",{CornerRadius=UDim.new(0,6),Parent=button}); state.mainNavigation.buttons[name]=button
end
state.mainNavigation.apply=function(preserveView)
    if not preserveView then
        local visible=state.mainNavigation.groups[state.mainNavigation.active] or {}
        for name,meta in pairs(categoryMeta) do meta.wrapper.Visible=visible[name]==true end
    end
    for name,button in pairs(state.mainNavigation.buttons) do
        button.BackgroundColor3=name==state.mainNavigation.active
            and (state.currentThemePalette and state.currentThemePalette.selection or Color3.fromRGB(62,60,70))
            or (state.currentThemePalette and state.currentThemePalette.surface2 or Color3.fromRGB(48,43,65))
        button.TextColor3=name==state.mainNavigation.active and (state.currentThemePalette and state.currentThemePalette.text or Color3.new(1,1,1))
            or (state.currentThemePalette and state.currentThemePalette.muted or Color3.fromRGB(180,170,205))
    end
    if not preserveView then content.CanvasPosition=Vector2.zero end
end
state.mainNavigation.select=function(name)
    if state.mainNavigation.groups[name] then state.mainNavigation.active=name; state.mainNavigation.apply() end
end
for name,button in pairs(state.mainNavigation.buttons) do button.MouseButton1Click:Connect(function() state.mainNavigation.select(name) end) end
state.mainNavigation.apply()

-- The launcher has its own visibility controls, independent of the main panel.
state.initializeLucidDock=function()
    state.themePalettes={
        Midnight={background=Color3.fromRGB(8,8,10),panel=Color3.fromRGB(15,15,19),surface=Color3.fromRGB(25,25,31),surface2=Color3.fromRGB(39,39,47),selection=Color3.fromRGB(52,52,62),stroke=Color3.fromRGB(58,58,68),scrollbar=Color3.fromRGB(70,70,82),icon=Color3.fromRGB(225,225,232),accent=Color3.fromRGB(88,88,102),text=Color3.fromRGB(240,240,245),muted=Color3.fromRGB(155,155,168)},
        Ocean={background=Color3.fromRGB(7,17,28),panel=Color3.fromRGB(12,27,43),surface=Color3.fromRGB(18,43,67),surface2=Color3.fromRGB(28,62,92),accent=Color3.fromRGB(55,155,255),text=Color3.fromRGB(240,240,245),muted=Color3.fromRGB(165,165,175)},
        Crimson={background=Color3.fromRGB(25,7,11),panel=Color3.fromRGB(42,12,18),surface=Color3.fromRGB(62,18,27),surface2=Color3.fromRGB(86,27,39),accent=Color3.fromRGB(235,65,70),text=Color3.fromRGB(240,240,245),muted=Color3.fromRGB(165,165,175)},
        Forest={background=Color3.fromRGB(6,20,13),panel=Color3.fromRGB(10,35,22),surface=Color3.fromRGB(16,52,32),surface2=Color3.fromRGB(24,73,44),accent=Color3.fromRGB(50,195,100),text=Color3.fromRGB(240,240,245),muted=Color3.fromRGB(165,165,175)},
        Violet={background=Color3.fromRGB(16,14,23),panel=Color3.fromRGB(24,22,34),surface=Color3.fromRGB(38,34,56),surface2=Color3.fromRGB(54,46,76),accent=Color3.fromRGB(145,90,235),text=Color3.fromRGB(240,240,245),muted=Color3.fromRGB(165,165,175)},
        Amber={background=Color3.fromRGB(26,17,5),panel=Color3.fromRGB(43,29,9),surface=Color3.fromRGB(63,43,14),surface2=Color3.fromRGB(87,60,20),accent=Color3.fromRGB(245,165,25),text=Color3.fromRGB(240,240,245),muted=Color3.fromRGB(165,165,175)},
    }
    state.themeColors={}; for name,palette in pairs(state.themePalettes) do state.themeColors[name]=palette.accent end
    local dock=create("Frame",{Name="LucidBottomDock",Size=UDim2.new(0,game.PlaceId==136070094363960 and 646 or 606,0,42),
        AnchorPoint=Vector2.new(0.5,1),Position=UDim2.new(0.5,0,1,-10),
        BackgroundColor3=Color3.fromRGB(17,17,22),BackgroundTransparency=0.12,
        BorderSizePixel=0,Active=true,Draggable=false,ZIndex=150,Parent=screenGui})
    state.lucidDock=dock
    create("UICorner",{CornerRadius=UDim.new(0,11),Parent=dock})
    state.lucidDockStroke=create("UIStroke",{Color=Color3.fromRGB(145,90,235),Thickness=1.2,Transparency=0.35,Parent=dock})
    local launcher=create("TextButton",{Name="LucidDockLauncher",Size=UDim2.fromOffset(36,36),
        AnchorPoint=Vector2.new(0,1),Position=dock.Position,BackgroundColor3=dock.BackgroundColor3,
        BorderSizePixel=0,Text="",Active=true,Visible=false,ZIndex=150,Parent=screenGui})
    create("UICorner",{CornerRadius=UDim.new(0,9),Parent=launcher})
    local launcherStroke=create("UIStroke",{Thickness=1.2,Transparency=0.35,Parent=launcher})
    local lens=create("Frame",{Size=UDim2.fromOffset(16,16),AnchorPoint=Vector2.new(0.5,0.5),
        Position=UDim2.fromScale(0.5,0.5),BackgroundTransparency=1,Rotation=45,ZIndex=151,Parent=launcher})
    create("UICorner",{CornerRadius=UDim.new(0,4),Parent=lens})
    local lensStroke=create("UIStroke",{Thickness=1.5,Parent=lens})
    local pupil=create("Frame",{Size=UDim2.fromOffset(7,7),Position=UDim2.fromScale(0.5,0.5),
        AnchorPoint=Vector2.new(0.5,0.5),BackgroundColor3=Color3.new(1,1,1),BorderSizePixel=0,
        ZIndex=152,Parent=lens})
    create("UICorner",{CornerRadius=UDim.new(1,0),Parent=pupil})
    local dockMode="expanded"
    state.refreshLucidDockVisibility=function()
        dock.Visible=dockMode=="expanded" and not state.photoModeEnabled
        launcher.Visible=dockMode=="minimized" and not state.photoModeEnabled
    end
    state.setLucidDockMode=function(mode)
        if mode=="minimized" and dockMode~="minimized" then
            local position=dock.Position
            launcher.Position=UDim2.new(position.X.Scale,position.X.Offset-dock.AbsoluteSize.X*dock.AnchorPoint.X,
                position.Y.Scale,position.Y.Offset)
        end
        dockMode=mode
        if mode~="expanded" and state.toggleCommandConsole then state.toggleCommandConsole(false) end
        state.refreshLucidDockVisibility()
    end
    state.restoreHiddenLucidDock=function()
        if dockMode~="hidden" or state.photoModeEnabled then return false end
        state.setLucidDockMode("expanded")
        return true
    end
    do
        local mouseButton=Enum.UserInputType.MouseButton1
        local touch=Enum.UserInputType.Touch
        local pointer,pointerStart,launcherStart
        local dragged=false
        launcher.InputBegan:Connect(function(input)
            if pointer or (input.UserInputType~=mouseButton and input.UserInputType~=touch) then return end
            pointer,pointerStart,launcherStart=input,input.Position,launcher.Position
            dragged=false
        end)
        track(UserInputService.InputChanged:Connect(function(input)
            if not pointer or not launcher.Visible then return end
            local mouseMove=pointer.UserInputType==mouseButton and input.UserInputType==Enum.UserInputType.MouseMovement
            local touchMove=pointer.UserInputType==touch and input==pointer
            if not mouseMove and not touchMove then return end

            local delta=input.Position-pointerStart
            if not dragged and delta.Magnitude<5 then return end
            dragged=true

            local area=screenGui.AbsoluteSize
            local size=launcher.AbsoluteSize
            local anchor=launcher.AnchorPoint
            local x=launcherStart.X.Scale*area.X+launcherStart.X.Offset+delta.X
            local y=launcherStart.Y.Scale*area.Y+launcherStart.Y.Offset+delta.Y
            local minX,minY=size.X*anchor.X,state.windowSafeTop(screenGui)+size.Y*anchor.Y
            local maxX=math.max(minX,area.X-size.X*(1-anchor.X))
            local maxY=math.max(minY,area.Y-size.Y*(1-anchor.Y))
            launcher.Position=UDim2.fromOffset(math.clamp(x,minX,maxX),math.clamp(y,minY,maxY))
        end))
        track(UserInputService.InputEnded:Connect(function(input)
            if input==pointer then pointer=nil end
        end))
        track(UserInputService.WindowFocusReleased:Connect(function() pointer=nil end))
        launcher.Activated:Connect(function(input)
            local kind=input.UserInputType
            if dragged and (kind==mouseButton or kind==touch) then return end
            state.setLucidDockMode("expanded")
        end)
    end

    local function dockControl(name,label,x,mode)
        local button=create("TextButton",{Name=name,Size=UDim2.fromOffset(22,26),
            Position=UDim2.new(1,x,0,8),BackgroundColor3=Color3.fromRGB(28,27,34),BorderSizePixel=0,
            Text=label,TextColor3=Color3.fromRGB(225,225,232),TextSize=15,
            Font=Enum.Font.GothamSemibold,ZIndex=151,Parent=dock})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=button})
        button.Activated:Connect(function()
            state.setLucidDockMode(mode)
            if mode=="hidden" then
                notifyLucid("Dock hidden","Press Right Alt to show the dock again",Color3.fromRGB(175,150,235))
            end
        end)
    end
    dockControl("MinimizeDock","−",-52,"minimized")
    dockControl("HideDock","×",-27,"hidden")
    local dragHandle=create("TextButton",{Name="DockDragHandle",Size=UDim2.new(0,42,0,4),
        AnchorPoint=Vector2.new(0.5,0.5),Position=UDim2.new(0.5,0,0,0),
        BackgroundColor3=Color3.fromRGB(82,58,145),BackgroundTransparency=0.15,BorderSizePixel=0,
        Text="",AutoButtonColor=false,Active=true,ZIndex=153,Parent=dock})
    create("UICorner",{CornerRadius=UDim.new(1,0),Parent=dragHandle})
    local function dockMetric(name,x,width)
        local label=create("TextLabel",{Name=name.."Metric",Size=UDim2.fromOffset(width,18),Position=UDim2.fromOffset(x,3),Active=true,
            BackgroundTransparency=1,Text="● "..name.." --",TextColor3=Color3.fromRGB(205,205,215),
            TextScaled=true,Font=Enum.Font.GothamSemibold,TextXAlignment=Enum.TextXAlignment.Left,
            TextYAlignment=Enum.TextYAlignment.Center,RichText=true,ZIndex=151,Parent=dock})
        create("UITextSizeConstraint",{MinTextSize=1,MaxTextSize=10,Parent=label})
        return label
    end
    local fpsLabel=dockMetric("FPS",8,60)
    local pingLabel=dockMetric("PING",72,80)
    local executorLabel=create("TextLabel",{Size=UDim2.new(0,82,0,16),Position=UDim2.new(0,8,0,22),Active=true,
        BackgroundTransparency=1,BorderSizePixel=0,Text="● Potassium",TextColor3=Color3.fromRGB(55,215,235),
        TextSize=9,Font=Enum.Font.GothamSemibold,TextXAlignment=Enum.TextXAlignment.Left,ZIndex=151,Parent=dock})
    executorLabel:SetAttribute("LucidSemanticText",true)
    local brand=create("TextLabel",{Size=UDim2.new(0,44,0,16),Position=UDim2.new(0,94,0,22),Active=true,
        BackgroundTransparency=1,BorderSizePixel=0,
        Text="LUCID",TextColor3=Color3.fromRGB(225,225,232),TextSize=9,Font=Enum.Font.GothamSemibold,
        ZIndex=151,Parent=dock})
    local buttonData={
        {"rbxassetid://7733960981","Home"},{"rbxassetid://7743875962","Player"},
        {"rbxassetid://7743878358","Tools"},{"rbxassetid://7733954760","World"},
        {"rbxassetid://7733970318","Panel"},{"rbxassetid://7743872929","Command"},
        {"rbxassetid://7743878358","Diagnostics"},
        {"rbxassetid://7734053495","Settings"},
    }
    if game.PlaceId==136070094363960 then
        table.insert(buttonData,{"rbxassetid://7733954760","Browser"})
    end
    state.lucidDockButtons={}
    state.lucidDockIcons={}
    local killButton=create("TextButton",{Name="LucidDockKillCount",Size=UDim2.fromOffset(66,28),
        Position=UDim2.fromOffset(154,7),BackgroundColor3=Color3.fromRGB(28,27,34),
        BackgroundTransparency=0.35,BorderSizePixel=0,Text="KILLS --",TextSize=10,
        TextColor3=Color3.fromRGB(215,195,245),Font=Enum.Font.GothamSemibold,ZIndex=151,Parent=dock})
    create("UICorner",{CornerRadius=UDim.new(0,6),Parent=killButton})
    local killHint=create("TextLabel",{Size=UDim2.fromOffset(192,22),AnchorPoint=Vector2.new(0.5,1),
        Position=UDim2.new(0.5,0,0,-4),BackgroundColor3=Color3.fromRGB(12,12,15),BorderSizePixel=0,
        Text="Click to share kill count in chat",TextSize=9,TextColor3=Color3.fromRGB(235,225,245),
        Font=Enum.Font.Gotham,Visible=false,ZIndex=160,Parent=killButton})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=killHint})
    killButton.MouseEnter:Connect(function() killHint.Visible=true end)
    killButton.MouseLeave:Connect(function() killHint.Visible=false end)
    killButton.MouseButton1Click:Connect(function()
        if state.announceKillCount then state.announceKillCount() end
    end)
    state.refreshDockKillCount=function(count,tracking)
        local text=(tracking or count>0) and ("KILLS "..tostring(count)) or "KILLS --"
        if killButton.Text~=text then killButton.Text=text end
        killHint.Text=tracking and "Click to share kill count in chat" or "No active kill-confirmation feed"
    end
    for index,item in ipairs(buttonData) do
        local button=create("ImageButton",{Size=UDim2.new(0,34,0,30),Position=UDim2.new(0,228+(index-1)*40,0,6),
            BackgroundColor3=Color3.fromRGB(28,27,34),BackgroundTransparency=1,BorderSizePixel=0,
            Image="",AutoButtonColor=false,ZIndex=151,Parent=dock})
        create("UICorner",{CornerRadius=UDim.new(0,6),Parent=button})
        local icon=create("ImageLabel",{Size=UDim2.new(0,15,0,15),AnchorPoint=Vector2.new(0.5,0.5),
            Position=UDim2.new(0.5,0,0.5,0),BackgroundTransparency=1,Image=item[1],
            ImageColor3=Color3.fromRGB(210,210,220),ScaleType=Enum.ScaleType.Fit,ZIndex=152,Parent=button})
        local tooltip=create("TextLabel",{Size=UDim2.new(0,70,0,20),AnchorPoint=Vector2.new(0.5,1),
            Position=UDim2.new(0.5,0,0,-4),BackgroundColor3=Color3.fromRGB(12,12,15),
            BackgroundTransparency=0.06,BorderSizePixel=0,Text=item[2],TextColor3=Color3.fromRGB(240,240,245),
            TextSize=9,Font=Enum.Font.GothamSemibold,Visible=false,ZIndex=160,Parent=button})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=tooltip})
        button.MouseEnter:Connect(function() tooltip.Visible=true end)
        button.MouseLeave:Connect(function() tooltip.Visible=false end)
        state.lucidDockButtons[item[2]]=button
        state.lucidDockIcons[item[2]]=icon
        button.MouseButton1Click:Connect(function()
            if item[2]=="Command" then
                if state.toggleCommandConsole then state.toggleCommandConsole() end
            elseif item[2]=="Browser" then
                if state.toggleServerBrowser then state.toggleServerBrowser() end
            elseif item[2]=="Diagnostics" then
                if state.toggleDiagnosticsDock then state.toggleDiagnosticsDock() end
            elseif item[2]=="Panel" then
                mainFrame.Visible=not mainFrame.Visible
            else
                mainFrame.Visible=true
                state.mainNavigation.select(item[2])
            end
            if state.refreshLucidDock then state.refreshLucidDock() end
        end)
    end
    state.refreshLucidDock=function()
        local accent=state.themeIconColor or state.accentColor or state.themeColors.Violet
        for name,button in pairs(state.lucidDockButtons) do
            local selected=(name~="Panel" and name~="Command" and name==state.mainNavigation.active and mainFrame.Visible)
                or (name=="Command" and state.commandConsole and state.commandConsole.Visible)
                or (name=="Browser" and state.serverBrowserVisible)
                or (name=="Diagnostics" and categoryMeta.Diagnostics.dock.Visible)
            button.BackgroundTransparency=selected and 0.15 or 1
            local icon=state.lucidDockIcons[name]
            if icon then icon.ImageColor3=(selected or (name=="Panel" and mainFrame.Visible)) and accent
                    or (state.currentThemePalette and state.currentThemePalette.muted or Color3.fromRGB(205,205,215)) end
        end
    end
    local dockDragInput
    local dockDragStart
    local dockStart
    local function beginDockDrag(input)
        if not dockDragInput and (input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch) then
            dockDragInput=input; dockDragStart=input.Position; dockStart=dock.Position
        end
    end
    fpsLabel.InputBegan:Connect(beginDockDrag); pingLabel.InputBegan:Connect(beginDockDrag); executorLabel.InputBegan:Connect(beginDockDrag)
    brand.InputBegan:Connect(beginDockDrag)
    dragHandle.InputBegan:Connect(beginDockDrag)
    track(UserInputService.InputChanged:Connect(function(input)
        if dockDragInput and dock.Visible and (input==dockDragInput or (dockDragInput.UserInputType==Enum.UserInputType.MouseButton1
            and input.UserInputType==Enum.UserInputType.MouseMovement)) then
            local delta=input.Position-dockDragStart
            dock.Position=UDim2.new(dockStart.X.Scale,dockStart.X.Offset+delta.X,dockStart.Y.Scale,dockStart.Y.Offset+delta.Y)
        end
    end))
    track(UserInputService.InputEnded:Connect(function(input)
        if input==dockDragInput then dockDragInput=nil end
    end))
    track(UserInputService.WindowFocusReleased:Connect(function() dockDragInput=nil end))
    local function fitDock()
        state.fitWindowToViewport(dock,true)
        state.fitWindowToViewport(launcher,false)
    end
    for _,object in ipairs({dock,launcher}) do
        track(object:GetPropertyChangedSignal("Position"):Connect(fitDock))
        track(object:GetPropertyChangedSignal("Visible"):Connect(fitDock))
    end
    track(screenGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitDock))
    fitDock()
    state.themeNewInstance=function(instance)
        local palette=state.currentThemePalette
        if not palette or instance:GetAttribute("LucidKeepColors") then return end
        if instance:IsA("GuiObject") then
            local role=instance:GetAttribute("LucidThemeBackgroundRole")
            if not role and instance.BackgroundTransparency<1 then
                local c=instance.BackgroundColor3
                local semantic=(c.R>c.G*1.45 and c.R>c.B*1.25) or (c.G>c.R*1.35 and c.G>c.B*1.15)
                if not semantic then
                    local brightness=(c.R+c.G+c.B)/3
                    role=brightness<0.09 and "background" or (brightness<0.17 and "panel" or (brightness<0.27 and "surface" or "surface2"))
                    instance:SetAttribute("LucidThemeBackgroundRole",role)
                end
            end
            if role and palette[role] then instance.BackgroundColor3=palette[role] end
            if instance:IsA("TextBox") then
                instance:SetAttribute("LucidThemeBackgroundRole","input")
                instance.BackgroundColor3=Color3.fromRGB(18,18,22)
                instance.BackgroundTransparency=0.05
            end
            if instance:IsA("ScrollingFrame") then instance.ScrollBarImageColor3=palette.scrollbar or palette.accent end
            if instance:IsA("ImageButton") or instance:IsA("ImageLabel") then
                instance:SetAttribute("LucidThemeIcon",true); instance.ImageColor3=palette.muted
            end
            if instance:IsA("TextLabel") or instance:IsA("TextButton") or instance:IsA("TextBox") then
                local textRole=instance:GetAttribute("LucidThemeTextRole")
                local interactive=instance:IsA("TextBox") or instance:IsA("TextButton")
                if interactive then textRole="text"; instance:SetAttribute("LucidThemeTextRole",textRole)
                elseif not textRole then
                    local c=instance.TextColor3
                    local semantic=instance:GetAttribute("LucidSemanticText")==true
                        or (c.R>c.G*1.5 and c.R>c.B*1.3) or (c.G>c.R*1.35 and c.G>c.B*1.1)
                    if not semantic then
                        textRole=(c.R+c.G+c.B)/3>0.62 and "text" or "muted"
                        instance:SetAttribute("LucidThemeTextRole",textRole)
                    end
                end
                if textRole then instance.TextColor3=palette[textRole] end
                if instance:IsA("TextBox") then
                    -- Inputs use neutral high-contrast colors regardless of
                    -- accent theme; tinted placeholders became hard to read.
                    instance.TextColor3=Color3.fromRGB(240,240,244)
                    instance.PlaceholderColor3=Color3.fromRGB(180,180,188)
                    instance.TextTransparency=0
                    instance.TextStrokeTransparency=1
                    instance.TextStrokeColor3=Color3.fromRGB(0,0,0)
                    instance.TextScaled=false
                    instance.TextSize=math.max(instance.TextSize,14)
                    instance.Font=Enum.Font.SourceSans
                end
            end
        elseif instance:IsA("UIStroke") then
            if instance.Parent and instance.Parent:IsA("TextBox") then
                instance:SetAttribute("LucidInputStroke",true)
                instance.Color=Color3.fromRGB(52,52,60)
                instance.Transparency=0.25
                return
            end
            local c=instance.Color
            local semantic=(c.R>c.G*1.5 and c.R>c.B*1.3) or (c.G>c.R*1.35 and c.G>c.B*1.1)
            if not semantic then instance:SetAttribute("LucidThemeStroke",true) end
            if instance:GetAttribute("LucidThemeStroke") then instance.Color=palette.stroke or palette.accent end
        end
    end
    state.applyAccentTheme=function(name)
        if not state.themePalettes[name] then name="Midnight" end
        local palette=state.themePalettes[name]
        state.accentTheme=name; state.accentColor=palette.accent; state.themeIconColor=palette.icon or palette.accent; state.currentThemePalette=palette
        for _,instance in ipairs(screenGui:GetDescendants()) do state.themeNewInstance(instance) end
        mainFrame.BackgroundColor3=palette.background; dock.BackgroundColor3=palette.background
        launcher.BackgroundColor3=palette.background
        launcherStroke.Color=palette.stroke or palette.accent
        lensStroke.Color=state.themeIconColor
        pupil.BackgroundColor3=palette.text
        mainStroke.Color=palette.stroke or palette.accent; state.lucidDockStroke.Color=palette.stroke or palette.accent
        if state.mainTitle then state.mainTitle.TextColor3=state.accentColor:Lerp(Color3.new(1,1,1),0.35) end
        if state.opacityFill then state.opacityFill.BackgroundColor3=state.accentColor end
        state.mainNavigation.apply(true); state.refreshLucidDock()
        if state.accentThemeLabel then state.accentThemeLabel.Text="Theme: "..name end
    end
    local frames=0
    local elapsed=0
    local function metricHex(value,low,mid,high,higherIsBetter)
        local red=Color3.fromRGB(235,70,80)
        local yellow=Color3.fromRGB(235,190,65)
        local green=Color3.fromRGB(75,225,135)
        local color
        if higherIsBetter then
            if value<=low then color=red elseif value>=high then color=green
            elseif value<=mid then color=red:Lerp(yellow,(value-low)/(mid-low))
            else color=yellow:Lerp(green,(value-mid)/(high-mid)) end
        else
            if value<=low then color=green elseif value>=high then color=red
            elseif value<=mid then color=green:Lerp(yellow,(value-low)/(mid-low))
            else color=yellow:Lerp(red,(value-mid)/(high-mid)) end
        end
        return string.format("#%02X%02X%02X",math.floor(color.R*255+0.5),math.floor(color.G*255+0.5),math.floor(color.B*255+0.5))
    end
    track(RunService.RenderStepped:Connect(function(dt)
        if not dock.Visible then return end
        frames=frames+1; elapsed=elapsed+dt
        local refreshInterval=state.lowPerformanceMode and 1 or 0.25
        if elapsed<refreshInterval then return end
        local fps=math.floor(frames/elapsed+0.5); frames=0; elapsed=0
        local measurement=state.latencyApi.current()
        local ping=measurement.data or measurement.network
        local fpsColor=metricHex(fps,60,180,300,true)
        local pingColor=ping and metricHex(ping,1,150,300,false) or "#A0A0A0"
        local fpsValue=fps>9999 and "9999+" or tostring(fps)
        local pingValue=ping and (ping>9999 and "9999+ms" or state.latencyApi.ms(ping):gsub(" ms$","ms")) or "--"
        local nextFps=string.format('<font color="%s">● FPS %s</font>',fpsColor,fpsValue)
        local nextPing=string.format('<font color="%s">● PING %s</font>',pingColor,pingValue)
        if fpsLabel.Text~=nextFps then fpsLabel.Text=nextFps end
        if pingLabel.Text~=nextPing then pingLabel.Text=nextPing end
    end))
    track(mainFrame:GetPropertyChangedSignal("Visible"):Connect(state.refreshLucidDock))
    state.applyAccentTheme(state.accentTheme)
end
state.initializeLucidDock()

local searchRow = create("Frame", {
    Size = UDim2.new(1, 0, 0, 30), BackgroundTransparency = 1,
    LayoutOrder = -20, Parent = content,
})
local searchBox = create("TextBox", {
    Size = UDim2.new(1, -94, 0, 26), BackgroundColor3 = Color3.fromRGB(38, 36, 52),
    BorderSizePixel = 0, Text = "", PlaceholderText = "Search tools...",
    TextColor3 = Color3.fromRGB(230, 225, 245), PlaceholderColor3 = Color3.fromRGB(120, 110, 150),
    TextSize = 12, Font = Enum.Font.Gotham, ClearTextOnFocus = true, Parent = searchRow,
})
create("UICorner", { CornerRadius = UDim.new(0, 6), Parent = searchBox })
local collapseBtn = create("TextButton", {
    Size = UDim2.new(0, 86, 0, 26), Position = UDim2.new(1, -86, 0, 0),
    BackgroundColor3 = Color3.fromRGB(50, 45, 70), BorderSizePixel = 0,
    Text = "Expand all", TextColor3 = Color3.fromRGB(205, 195, 235),
    TextSize = 10, Font = Enum.Font.GothamSemibold, Parent = searchRow,
})
create("UICorner", { CornerRadius = UDim.new(0, 6), Parent = collapseBtn })
local searchResults=create("Frame",{Size=UDim2.new(1,0,0,0),AutomaticSize=Enum.AutomaticSize.Y,
    BackgroundTransparency=1,Visible=false,LayoutOrder=-19,Parent=content})
create("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,3),Parent=searchResults})
local allExpanded = false
collapseBtn.MouseButton1Click:Connect(function()
    allExpanded = not allExpanded
    for _, meta in pairs(categoryMeta) do meta.setOpen(allExpanded) end
    collapseBtn.Text = allExpanded and "Collapse all" or "Expand all"
end)
local function cleanSearchLabel(item)
    if not (item:IsA("TextButton") or item:IsA("TextBox") or item:IsA("TextLabel")) then return nil end
    if item.Name=="LucidFavoriteCaption" then return nil end
    local label=item.Text
    if item:IsA("TextBox") and (not label or label=="") then label=item.PlaceholderText end
    label=tostring(label or ""):gsub("<.->",""):gsub("%s+"," "):match("^%s*(.-)%s*$")
    if label=="" or #label>90 then return nil end
    -- Live reports/status blocks are implementation details, not useful tools.
    if item:IsA("TextLabel") and (item.Font==Enum.Font.Code or item.Text:find("\n",1,true)
        or item.AbsoluteSize.Y>28 or item.TextWrapped) then return nil end
    return label
end
searchBox:GetPropertyChangedSignal("Text"):Connect(function()
    local query = searchBox.Text:lower():match("^%s*(.-)%s*$")
    for _,child in ipairs(searchResults:GetChildren()) do if child:IsA("GuiObject") then child:Destroy() end end
    searchResults.Visible=query~=""
    local candidates={}
    local seen={}
    for name, meta in pairs(categoryMeta) do
        -- Search has its own compact result view. Never expand whole categories
        -- underneath it, since that mixes diagnostics and unrelated controls in.
        meta.wrapper.Visible = query=="" and (state.mainNavigation.groups[state.mainNavigation.active] or {})[name]==true
        if query~="" then
            if name:lower():find(query,1,true) then
                table.insert(candidates,{category=name,label="Open "..name,target=meta.header,meta=meta})
            end
            for _,item in ipairs(meta.body:GetDescendants()) do
                local label=cleanSearchLabel(item)
                local key=label and (name.."\0"..label:lower()) or nil
                if label and label:lower():find(query,1,true) and not seen[key] then
                    seen[key]=true
                    table.insert(candidates,{category=name,label=label,target=item,meta=meta})
                end
            end
        end
    end
    if query~="" then
        table.sort(candidates,function(a,b)
            local aStart=a.label:lower():sub(1,#query)==query and 0 or 1
            local bStart=b.label:lower():sub(1,#query)==query and 0 or 1
            if aStart~=bStart then return aStart<bStart end
            if a.category~=b.category then return a.category<b.category end
            return a.label:lower()<b.label:lower()
        end)
        local shown=math.min(#candidates,12)
        local summary=create("TextLabel",{Size=UDim2.new(1,0,0,18),BackgroundTransparency=1,
            Text=#candidates==0 and "No matching tools" or (tostring(#candidates).." matching tool"..(#candidates==1 and "" or "s")),
            TextColor3=Color3.fromRGB(155,145,180),TextSize=9,Font=Enum.Font.Gotham,
            TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=0,Parent=searchResults})
        create("UIPadding",{PaddingLeft=UDim.new(0,4),Parent=summary})
        for index=1,shown do
            local candidate=candidates[index]
            local result=create("TextButton",{Size=UDim2.new(1,0,0,28),BackgroundColor3=Color3.fromRGB(46,40,64),
                BorderSizePixel=0,Text=candidate.label.."   ·   "..candidate.category,
                TextColor3=Color3.fromRGB(225,215,240),TextSize=10,Font=Enum.Font.Gotham,
                TextXAlignment=Enum.TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd,
                LayoutOrder=index,Parent=searchResults})
            create("UICorner",{CornerRadius=UDim.new(0,5),Parent=result})
            create("UIPadding",{PaddingLeft=UDim.new(0,8),PaddingRight=UDim.new(0,8),Parent=result})
            result.MouseButton1Click:Connect(function()
                local resultMeta=candidate.meta
                local targetItem=candidate.target
                state.mainNavigation.select(state.mainNavigation.categoryGroup[candidate.category] or "Home")
                resultMeta.setOpen(true); searchBox.Text=""
                task.defer(function()
                    local target=(targetItem and targetItem.Parent and targetItem.AbsolutePosition.Y or resultMeta.wrapper.AbsolutePosition.Y)
                        -content.AbsolutePosition.Y+content.CanvasPosition.Y-6
                    content.CanvasPosition=Vector2.new(0,math.max(0,target))
                end)
            end)
        end
        if #candidates>shown then
            create("TextLabel",{Size=UDim2.new(1,0,0,18),BackgroundTransparency=1,
                Text="+ "..tostring(#candidates-shown).." more — refine your search",TextColor3=Color3.fromRGB(145,130,175),
                TextSize=9,Font=Enum.Font.Gotham,LayoutOrder=shown+1,Parent=searchResults})
        end
    end
end)

local function useCategory(name)
    currentSection = categories[name]
end

-- ============================================================
-- HELPERS
-- ============================================================
local function sectionLabel(text, order)
    return create("TextLabel", {
        Size                   = UDim2.new(1, 0, 0, 18),
        BackgroundTransparency = 1,
        Text                   = text,
        TextColor3             = Color3.fromRGB(170, 155, 220),
        TextSize               = 13,
        Font                   = Enum.Font.GothamSemibold,
        TextXAlignment         = Enum.TextXAlignment.Left,
        LayoutOrder            = order,
        Parent                 = currentSection,
    })
end

local function rowFrame(order, height)
    return create("Frame", {
        Size                   = UDim2.new(1, 0, 0, height or 30),
        BackgroundTransparency = 1,
        LayoutOrder            = order,
        Parent                 = currentSection,
    })
end

local function styledBox(parent, props)
    local palette=state.currentThemePalette
    local box = create("TextBox", {
        BackgroundColor3       = Color3.fromRGB(18,18,22),
        BackgroundTransparency = 0.05,
        TextColor3             = Color3.fromRGB(240,240,244),
        PlaceholderColor3      = Color3.fromRGB(180,180,188),
        TextSize               = 14,
        Font                   = Enum.Font.SourceSans,
        BorderSizePixel        = 0,
        ClearTextOnFocus       = true,
        Parent                 = parent,
    })
    for k, v in pairs(props) do box[k] = v end
    -- Keep every writable field readable even if a caller supplies legacy
    -- violet styling or the active theme changes later.
    box.BackgroundColor3=Color3.fromRGB(18,18,22)
    box.BackgroundTransparency=0.05
    box.TextColor3=Color3.fromRGB(240,240,244)
    box.PlaceholderColor3=Color3.fromRGB(180,180,188)
    box.TextTransparency=0
    box.TextStrokeTransparency=1
    box.TextStrokeColor3=Color3.fromRGB(0,0,0)
    box.TextScaled=false
    box.TextSize=math.max(box.TextSize,14)
    box.Font=Enum.Font.SourceSans
    create("UICorner", { CornerRadius = UDim.new(0, 6), Parent = box })
    box:SetAttribute("LucidThemeBackgroundRole","input")
    box:SetAttribute("LucidThemeTextRole","text")
    local inputStroke=create("UIStroke", { Color=Color3.fromRGB(52,52,60),Transparency=0.25,Thickness=1,Parent=box })
    inputStroke:SetAttribute("LucidInputStroke",true)
    return box
end

state.addRenameButton=function(row,label,name,rightOffset,rename)
    local button=create("TextButton",{Name="RenameButton",Size=UDim2.fromOffset(26,26),
        Position=UDim2.new(1,-rightOffset,0,0),BackgroundColor3=Color3.fromRGB(64,53,89),
        BorderSizePixel=0,Text="",TextColor3=Color3.fromRGB(240,233,250),Parent=row})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=button})
    local pencil=create("Frame",{Name="Pencil",Size=UDim2.fromScale(1,1),BackgroundTransparency=1,Parent=button})
    local check=create("Frame",{Name="Check",Size=UDim2.fromScale(1,1),BackgroundTransparency=1,Visible=false,Parent=button})
    local function stroke(parent,x1,y1,x2,y2,thickness)
        local dx,dy=x2-x1,y2-y1
        local line=create("Frame",{AnchorPoint=Vector2.new(0.5,0.5),Position=UDim2.fromOffset((x1+x2)/2,(y1+y2)/2),
            Size=UDim2.fromOffset(math.sqrt(dx*dx+dy*dy),thickness),Rotation=math.deg(math.atan2(dy,dx)),
            BackgroundColor3=button.TextColor3,BorderSizePixel=0})
        line:SetAttribute("LucidThemeBackgroundRole","text")
        if state.themeNewInstance then state.themeNewInstance(line) end
        line.Parent=parent
    end
    stroke(pencil,7,19,10,16,2)
    stroke(pencil,9,17,16,10,5)
    stroke(pencil,17,9,19,7,5)
    stroke(check,7,13,11.5,17.5,2)
    stroke(check,10.5,17.5,19,9,2)
    local editor
    local function closeEditor()
        local box=editor
        editor=nil
        if box then box:Destroy() end
        if label.Parent then label.Visible=true end
        if button.Parent then
            pencil.Visible=true
            check.Visible=false
        end
    end
    local function submit()
        if not editor then return end
        local newName=editor.Text:match("^%s*(.-)%s*$")
        if newName==name then closeEditor(); return end
        if newName=="" or newName:find("%c") then
            notifyLucid("Rename","Enter a valid name",Color3.fromRGB(235,175,70)); return
        end
        local ok,message=rename(newName)
        if ok then closeEditor() end
        if message then notifyLucid("Rename",message,ok and Color3.fromRGB(75,210,120) or Color3.fromRGB(235,175,70)) end
    end
    button.Activated:Connect(function()
        if editor then submit(); return end
        editor=styledBox(row,{Size=label.Size,Position=label.Position,Text=name,ClearTextOnFocus=false})
        label.Visible=false
        pencil.Visible=false
        check.Visible=true
        editor.FocusLost:Connect(function(enterPressed) if enterPressed then submit() end end)
        editor.InputBegan:Connect(function(input) if input.KeyCode==Enum.KeyCode.Escape then closeEditor() end end)
        editor:CaptureFocus()
    end)
end

local layoutOrder = 0
local function nextOrder()
    layoutOrder = layoutOrder + 1
    return layoutOrder
end

-- Favorites live in their own function scope to stay below executor register
-- limits. Only the registration closure remains in the root chunk.
local favoriteRegistry = {}
local favoriteStatusRegistry = {}
local activeFeatures = {}
state.featureNavigationGroups={}
state.refreshNavigationCounts=function()
    local counts={Home=0,Player=0,World=0,Tools=0,Settings=0}
    for name,enabled in pairs(activeFeatures) do
        local group=state.featureNavigationGroups[name]
        if enabled and group then counts[group]=(counts[group] or 0)+1 end
    end
    for name,button in pairs(state.mainNavigation.buttons) do
        local count=counts[name] or 0; button.Text=name..(count>0 and (" · "..count) or "")
    end
end
local registerFavorite = (function()
    useCategory("Favorites")
    sectionLabel("Pinned Tools", nextOrder())

    local controlsRow = rowFrame(nextOrder(), 30)
    local detachButton = create("TextButton", {
        Size=UDim2.new(1,0,0,26), BackgroundColor3=Color3.fromRGB(65,52,95),
        BorderSizePixel=0, Text="Detach Favorites Window", TextColor3=Color3.fromRGB(235,225,250),
        TextSize=11, Font=Enum.Font.GothamSemibold, Parent=controlsRow,
    })
    create("UICorner", { CornerRadius=UDim.new(0,6), Parent=detachButton })

    local attachedHost = create("Frame", {
        Size=UDim2.new(1,0,0,0), AutomaticSize=Enum.AutomaticSize.Y,
        BackgroundTransparency=1, LayoutOrder=nextOrder(), Parent=currentSection,
    })
    local favoritesList = create("Frame", {
        Size=UDim2.new(1,0,0,0), AutomaticSize=Enum.AutomaticSize.Y,
        BackgroundTransparency=1, Parent=attachedHost,
    })
    create("UIListLayout", { SortOrder=Enum.SortOrder.LayoutOrder, Padding=UDim.new(0,5), Parent=favoritesList })
    local emptyLabel = create("TextLabel", {
        Size=UDim2.new(1,0,0,24), BackgroundTransparency=1, Text="Star a tool to pin it here",
        TextColor3=Color3.fromRGB(135,125,155), TextSize=11, Font=Enum.Font.Gotham,
        LayoutOrder=-1, Parent=favoritesList,
    })

    local dock = create("Frame", {
        Name="LucidPinnedFavoritesWindow", Size=UDim2.new(0,250,0,300),
        Position=UDim2.new(0.5,170,0.5,-150), BackgroundColor3=Color3.fromRGB(24,22,34),
        BackgroundTransparency=0.15, BorderSizePixel=0, Active=true, Draggable=true,
        Visible=false, Parent=screenGui,
    })
    create("UICorner", { CornerRadius=UDim.new(0,9), Parent=dock })
    create("UIStroke", { Color=Color3.fromRGB(115,85,190), Thickness=1.3, Parent=dock })
    create("TextLabel", {
        Size=UDim2.new(1,-104,0,34), Position=UDim2.new(0,10,0,0), BackgroundTransparency=1,
        Text="★  Lucid Favorites", TextColor3=Color3.fromRGB(255,215,70), TextSize=14,
        Font=Enum.Font.GothamBold, TextXAlignment=Enum.TextXAlignment.Left, Parent=dock,
    })
    local attachButton=create("TextButton", {
        Size=UDim2.new(0,28,0,26), Position=UDim2.new(1,-32,0,4), BackgroundColor3=Color3.fromRGB(105,65,75),
        BorderSizePixel=0, Text="X", TextColor3=Color3.fromRGB(255,240,245), TextSize=12,
        Font=Enum.Font.GothamBold, Parent=dock,
    })
    create("UICorner", { CornerRadius=UDim.new(0,6), Parent=attachButton })
    local pinned=false
    local pinButton=create("TextButton",{
        Size=UDim2.new(0,28,0,26),Position=UDim2.new(1,-96,0,4),BackgroundColor3=Color3.fromRGB(65,58,85),
        BorderSizePixel=0,Text="Pin",TextColor3=Color3.fromRGB(220,210,235),TextSize=9,
        Font=Enum.Font.GothamSemibold,Parent=dock,
    })
    create("UICorner",{CornerRadius=UDim.new(0,6),Parent=pinButton})
    local function setPinned(value)
        pinned=value==true; pinButton.Text=pinned and "ON" or "Pin"
        pinButton.BackgroundColor3=pinned and Color3.fromRGB(150,115,45) or Color3.fromRGB(65,58,85)
    end
    pinButton.MouseButton1Click:Connect(function() setPinned(not pinned) end)
    local dockCollapse=create("TextButton",{Size=UDim2.new(0,28,0,26),Position=UDim2.new(1,-64,0,4),
        BackgroundColor3=Color3.fromRGB(65,58,85),BorderSizePixel=0,Text="-",TextColor3=Color3.new(1,1,1),
        TextSize=14,Font=Enum.Font.GothamBold,Parent=dock})
    create("UICorner",{CornerRadius=UDim.new(0,6),Parent=dockCollapse})
    local dockContent=create("ScrollingFrame", {
        Size=UDim2.new(1,-16,1,-60), Position=UDim2.new(0,8,0,38), BackgroundTransparency=1,
        BorderSizePixel=0, ScrollBarThickness=3, AutomaticCanvasSize=Enum.AutomaticSize.Y,
        ScrollingDirection=Enum.ScrollingDirection.Y,VerticalScrollBarInset=Enum.ScrollBarInset.Always,
        CanvasSize=UDim2.new(), Parent=dock,
    })
    local dockResize=makeResizableWindow(dock,210,120)

    local detached=false
    local favoriteCount=0
    local function setDetached(value)
        detached=value
        if detached then
            favoritesList.Parent=dockContent
            dock.Visible=true
            detachButton.Text="Favorites Detached"
        else
            favoritesList.Parent=attachedHost
            dock.Visible=false
            detachButton.Text="Detach Favorites Window"
        end
    end
    detachButton.MouseButton1Click:Connect(function() setDetached(not detached) end)
    attachButton.MouseButton1Click:Connect(function() setDetached(false) end)
    addCleanup(function() setDetached(false) end)
    local dockExpanded=true
    local layout
    local function setMinimized(value)
        if dockExpanded==not value then return end
        if value then layout.expandedHeight=dock.Size.Y.Offset end
        dockExpanded=not value
        dockContent.Visible=dockExpanded
        dockResize.Visible=dockExpanded
        dock.Size=UDim2.fromOffset(dock.Size.X.Offset,value and 34 or layout.expandedHeight)
        dockCollapse.Text=value and "+" or "-"
    end
    dockCollapse.MouseButton1Click:Connect(function() setMinimized(dockExpanded) end)
    layout=registerDetachableWindow(dock,function() return pinned end,function() return detached end,setPinned,setDetached,
        function() return not dockExpanded end,setMinimized)

    return function(label, trigger, source)
        local starred=false
        local favoriteEntry=nil
        local favoriteCheck=nil
        local function refreshFavoriteCheck(enabled)
            if favoriteCheck then favoriteCheck.Visible=enabled==true end
        end
        favoriteStatusRegistry[label]=refreshFavoriteCheck
        local starWidth,starGap=24,3
        local isButton=source:IsA("TextButton")
        local starParent=isButton and source or source.Parent
        local caption=source
        local captionLeft=0
        if isButton then
            -- Keep the button's Text available to callers and reserve a separate
            -- area for its visible caption so changing text cannot cover the star.
            captionLeft=5
            caption=create("TextLabel",{
                Name="LucidFavoriteCaption",Size=UDim2.new(1,-(captionLeft*2+starWidth+starGap),1,0),
                Position=UDim2.fromOffset(captionLeft,0),BackgroundTransparency=1,
                Text=source.Text,TextSize=source.TextSize,TextColor3=source.TextColor3,FontFace=source.FontFace,
                TextTruncate=Enum.TextTruncate.AtEnd,ZIndex=source.ZIndex+1,Parent=source,
            })
            source.TextTransparency=1
            source.TextStrokeTransparency=1
            for _,property in ipairs({"Text","TextSize","TextColor3","FontFace"}) do
                track(source:GetPropertyChangedSignal(property):Connect(function() caption[property]=source[property] end))
            end
        end
        local star=create("TextButton", {
            Size=UDim2.new(0,starWidth,0,24), Position=UDim2.new(0,0,0.5,-12),
            BackgroundTransparency=1, BorderSizePixel=0, Text="☆",
            TextColor3=Color3.fromRGB(145,135,165), TextSize=18,
            Font=Enum.Font.GothamBold, ZIndex=8, Parent=starParent,
        })
        local function refreshStarPosition()
            local slotWidth=caption.AbsoluteSize.X
            local textWidth=math.min(slotWidth,caption.TextBounds.X)
            local textEnd=isButton and (slotWidth+textWidth)*0.5 or textWidth
            star.Position=UDim2.new(0,captionLeft+math.ceil(textEnd/panelLayoutScale(caption))+starGap,0.5,-12)
        end
        refreshStarPosition()
        track(caption:GetPropertyChangedSignal("TextBounds"):Connect(refreshStarPosition))
        track(caption:GetPropertyChangedSignal("AbsoluteSize"):Connect(refreshStarPosition))
        local function setStar(value)
            if starred==value then return end
            starred=not starred
            state.favoriteNames[label]=starred or nil
            star.Text=starred and "★" or "☆"
            star.TextColor3=starred and Color3.fromRGB(255,215,55) or Color3.fromRGB(145,135,165)
            if starred then
                favoriteCount=favoriteCount+1
                emptyLabel.Visible=false
                favoriteEntry=create("Frame",{
                    Size=UDim2.new(1,0,0,28),BackgroundTransparency=1,
                    LayoutOrder=favoriteCount,Parent=favoritesList,
                })
                local favoriteButton=create("TextButton", {
                    Size=UDim2.fromScale(1,1), BackgroundColor3=Color3.fromRGB(48,42,68),
                    BorderSizePixel=0, Text="★  "..label, TextColor3=Color3.fromRGB(245,230,170),
                    TextSize=11, Font=Enum.Font.GothamSemibold, Parent=favoriteEntry,
                })
                create("UICorner", { CornerRadius=UDim.new(0,6), Parent=favoriteButton })
                create("UIPadding",{PaddingLeft=UDim.new(0,8),PaddingRight=UDim.new(0,28),Parent=favoriteButton})
                favoriteCheck=create("TextLabel",{Size=UDim2.new(0,24,1,0),Position=UDim2.new(1,-28,0,0),
                    BackgroundTransparency=1,Text="✓",TextColor3=Color3.fromRGB(75,225,120),
                    TextSize=17,Font=Enum.Font.GothamBold,ZIndex=3,Visible=activeFeatures[label]==true,
                    Parent=favoriteEntry})
                favoriteButton.MouseButton1Click:Connect(function()
                    -- Run after the GUI click releases so mouse-lock/shift-lock
                    -- input state is identical to using the original control.
                    task.defer(trigger)
                end)
            else
                favoriteCount=math.max(0,favoriteCount-1)
                if favoriteEntry then favoriteEntry:Destroy(); favoriteEntry=nil end
                favoriteCheck=nil
                emptyLabel.Visible=favoriteCount==0
            end
        end
        star.MouseButton1Click:Connect(function() setStar(not starred) end)
        favoriteRegistry[label]=setStar
        if state.favoriteNames[label] then task.defer(function() setStar(true) end) end
    end
end)()

local toggleRegistry = {}
local statusLabelRef = nil
local function refreshFeatureStatus()
    if not statusLabelRef then return end
    local enabled = { "Anti-AFK" }
    for name, on in pairs(activeFeatures) do
        if on then table.insert(enabled, name) end
    end
    table.sort(enabled)
    statusLabelRef.Text = table.concat(enabled, "  •  ")
end

local function createToggle(labelText, order, default, callback)
    local row = rowFrame(order)
    for categoryName,body in pairs(categories) do
        if row:IsDescendantOf(body) then
            state.featureNavigationGroups[labelText]=state.mainNavigation.categoryGroup[categoryName]
            break
        end
    end

    local label=create("TextLabel", {
        Size                   = UDim2.new(1, -94, 1, 0),
        BackgroundTransparency = 1,
        Text                   = labelText,
        TextColor3             = Color3.fromRGB(210, 210, 220),
        TextSize               = 13,
        Font                   = Enum.Font.Gotham,
        TextXAlignment         = Enum.TextXAlignment.Left,
        TextTruncate           = Enum.TextTruncate.AtEnd,
        Parent                 = row,
    })

    local toggleBg = create("Frame", {
        Size              = UDim2.new(0, 44, 0, 22),
        Position          = UDim2.new(1, -48, 0.5, -11),
        BackgroundColor3  = default and Color3.fromRGB(80, 200, 120) or Color3.fromRGB(60, 60, 70),
        BorderSizePixel   = 0,
        Parent            = row,
    })
    create("UICorner", { CornerRadius = UDim.new(1, 0), Parent = toggleBg })

    local knob = create("Frame", {
        Size              = UDim2.new(0, 16, 0, 16),
        Position          = default and UDim2.new(1, -19, 0.5, -8) or UDim2.new(0, 3, 0.5, -8),
        BackgroundColor3  = Color3.fromRGB(255, 255, 255),
        BorderSizePixel   = 0,
        Parent            = toggleBg,
    })
    create("UICorner", { CornerRadius = UDim.new(1, 0), Parent = knob })

    local enabled = default
    local btn = create("TextButton", {
        Size                   = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Text                   = "",
        Parent                 = toggleBg,
    })

    local function setToggle(value,silent)
        local previous=enabled
        enabled = value == true
        toggleBg.BackgroundColor3 = enabled and Color3.fromRGB(80, 200, 120) or Color3.fromRGB(60, 60, 70)
        knob.Position = enabled and UDim2.new(1, -19, 0.5, -8) or UDim2.new(0, 3, 0.5, -8)
        activeFeatures[labelText] = enabled
        state.refreshNavigationCounts()
        if favoriteStatusRegistry[labelText] then favoriteStatusRegistry[labelText](enabled) end
        refreshFeatureStatus()
        if callback then callback(enabled) end
        if previous~=enabled and not silent then
            state.pushUndo(labelText,function() setToggle(previous,true) end)
            notifyLucid(labelText,enabled and "Enabled" or "Disabled",
                enabled and Color3.fromRGB(75,210,120) or Color3.fromRGB(215,105,115))
        end
    end

    local function fireToggle()
        setToggle(not enabled)
    end

    btn.MouseButton1Click:Connect(fireToggle)
    registerFavorite(labelText, fireToggle, label)

    toggleRegistry[labelText] = setToggle
    activeFeatures[labelText] = default == true
    state.refreshNavigationCounts()
    return function() return enabled end, fireToggle, setToggle
end

local function createInlineToggle(parent, default)
    local toggleBg = create("Frame", {
        Size              = UDim2.new(0, 44, 0, 22),
        Position          = UDim2.new(1, -48, 0.5, -11),
        BackgroundColor3  = default and Color3.fromRGB(80, 200, 120) or Color3.fromRGB(60, 60, 70),
        BorderSizePixel   = 0,
        Parent            = parent,
    })
    create("UICorner", { CornerRadius = UDim.new(1, 0), Parent = toggleBg })

    local knob = create("Frame", {
        Size              = UDim2.new(0, 16, 0, 16),
        Position          = default and UDim2.new(1, -19, 0.5, -8) or UDim2.new(0, 3, 0.5, -8),
        BackgroundColor3  = Color3.fromRGB(255, 255, 255),
        BorderSizePixel   = 0,
        Parent            = toggleBg,
    })
    create("UICorner", { CornerRadius = UDim.new(1, 0), Parent = knob })

    local enabled = default
    local changeCallback = nil
    local btn = create("TextButton", {
        Size                   = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Text                   = "",
        Parent                 = toggleBg,
    })

    local function toggle(callback)
        changeCallback = callback
        btn.MouseButton1Click:Connect(function()
            enabled = not enabled
            toggleBg.BackgroundColor3 = enabled and Color3.fromRGB(80, 200, 120) or Color3.fromRGB(60, 60, 70)
            knob.Position = enabled and UDim2.new(1, -19, 0.5, -8) or UDim2.new(0, 3, 0.5, -8)
            if changeCallback then changeCallback(enabled) end
        end)
    end

    local function setInline(value)
        enabled=value==true
        toggleBg.BackgroundColor3=enabled and Color3.fromRGB(80,200,120) or Color3.fromRGB(60,60,70)
        knob.Position=enabled and UDim2.new(1,-19,0.5,-8) or UDim2.new(0,3,0.5,-8)
        if changeCallback then changeCallback(enabled) end
    end
    return toggle, function() return enabled end, setInline
end

-- ════════════════════════════════════════════════════════════
--  SECTION 0 ─ GUI OPACITY
-- ════════════════════════════════════════════════════════════
useCategory("Interface")
sectionLabel("GUI Opacity", nextOrder())

local opacRow = rowFrame(nextOrder())

local opacSlider = create("Frame", {
    Size              = UDim2.new(0.6, 0, 0, 6),
    Position          = UDim2.new(0, 0, 0.5, -3),
    BackgroundColor3  = Color3.fromRGB(50, 50, 65),
    BorderSizePixel   = 0,
    Parent            = opacRow,
})
create("UICorner", { CornerRadius = UDim.new(1, 0), Parent = opacSlider })

local opacFill = create("Frame", {
    Size              = UDim2.new(0.9, 0, 1, 0),
    BackgroundColor3  = Color3.fromRGB(130, 90, 230),
    BorderSizePixel   = 0,
    Parent            = opacSlider,
})
state.opacityFill=opacFill
create("UICorner", { CornerRadius = UDim.new(1, 0), Parent = opacFill })

local opacBox = styledBox(opacRow, {
    Size     = UDim2.new(0, 55, 0, 24),
    Position = UDim2.new(1, -55, 0.5, -12),
    Text     = "90%",
})

local function setOpacity(pct)
    pct = math.clamp(pct, 0, 100)
    local transparency = 1 - (pct / 100)
    mainFrame.BackgroundTransparency = transparency
    titleBar.BackgroundTransparency  = math.clamp(transparency - 0.1, 0, 1)
    opacFill.Size = UDim2.new(pct / 100, 0, 1, 0)
    opacBox.Text  = tostring(math.floor(pct + 0.5)) .. "%"
end

local draggingOpac = false
opacSlider.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        draggingOpac = true
    end
end)
UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        draggingOpac = false
    end
end)
UserInputService.InputChanged:Connect(function(input)
    if draggingOpac and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
        local rel = math.clamp((input.Position.X - opacSlider.AbsolutePosition.X) / opacSlider.AbsoluteSize.X, 0, 1)
        setOpacity(rel * 100)
    end
end)

opacBox.FocusLost:Connect(function()
    local raw = opacBox.Text:gsub("%%", "")
    local num = tonumber(raw)
    if num then
        setOpacity(num)
    else
        setOpacity(90)
    end
end)

setOpacity(90) -- opaque black starter appearance from the v5 reference

sectionLabel("Interface Theme",nextOrder())
state.accentThemeLabel=create("TextLabel",{Size=UDim2.new(1,0,0,20),BackgroundTransparency=1,
    Text="Theme: "..tostring(state.accentTheme),TextColor3=Color3.fromRGB(210,205,225),
    TextSize=10,Font=Enum.Font.GothamSemibold,TextXAlignment=Enum.TextXAlignment.Left,
    LayoutOrder=nextOrder(),Parent=currentSection})
state.initializeAccentThemeControls=function()
    for rowIndex,names in ipairs({{"Midnight","Ocean","Crimson"},{"Forest","Violet","Amber"}}) do
        local row=rowFrame(nextOrder(),28)
        for index,name in ipairs(names) do
            local color=state.themeColors[name]
            local button=create("TextButton",{Size=UDim2.new(0.32,0,0,25),Position=UDim2.new((index-1)*0.34,0,0,1),
                BackgroundColor3=color,BackgroundTransparency=0.12,BorderSizePixel=0,Text=name,
                TextColor3=name=="Midnight" and Color3.fromRGB(30,30,36) or Color3.new(1,1,1),
                TextSize=9,Font=Enum.Font.GothamSemibold,Parent=row})
            create("UICorner",{CornerRadius=UDim.new(0,5),Parent=button})
            button.MouseButton1Click:Connect(function() state.applyAccentTheme(name) end)
        end
    end
    state.applyAccentTheme(state.accentTheme)
end
state.initializeAccentThemeControls()

sectionLabel("Frame Rate",nextOrder())
state.initializeFPSUnlock=function()
    local row=rowFrame(nextOrder(),30)
    create("TextLabel",{Size=UDim2.new(1,-80,1,0),BackgroundTransparency=1,Text="FPS limit",
        TextColor3=state.currentThemePalette and state.currentThemePalette.text or Color3.fromRGB(210,205,225),
        TextSize=11,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,Parent=row})
    local box=styledBox(row,{Size=UDim2.new(0,72,0,25),Position=UDim2.new(1,-72,0.5,-12),Text=tostring(state.fpsCapValue)})
    local status=create("TextLabel",{Size=UDim2.new(1,0,0,22),BackgroundTransparency=1,
        Text="FPS cap ready",TextColor3=Color3.fromRGB(145,190,160),TextSize=10,
        Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=nextOrder(),Parent=currentSection})
    local function getSetter()
        local environment=(getgenv and getgenv()) or _G
        return environment.setfpscap or environment.set_fps_cap or environment.set_fpscap
    end
    local function applyCap(value)
        local setter=getSetter()
        if type(setter)~="function" then
            status.Text="FPS unlock unavailable in this executor"
            status.TextColor3=Color3.fromRGB(230,105,115)
            return false
        end
        local ok,err=pcall(setter,value)
        status.Text=ok and (value==240 and "Roblox 240 FPS cap restored" or ("FPS cap set to "..value))
            or ("FPS cap failed: "..tostring(err))
        status.TextColor3=ok and Color3.fromRGB(90,220,135) or Color3.fromRGB(230,105,115)
        return ok
    end
    local function readValue()
        state.fpsCapValue=math.clamp(math.floor((tonumber(box.Text) or state.fpsCapValue)+0.5),30,1000)
        box.Text=tostring(state.fpsCapValue)
        if state.fpsCapEnabled then applyCap(state.fpsCapValue) end
    end
    box.FocusLost:Connect(readValue)
    state.setFPSCapValue=function(value)
        state.fpsCapValue=math.clamp(math.floor((tonumber(value) or state.fpsCapValue)+0.5),30,1000)
        box.Text=tostring(state.fpsCapValue)
        if state.fpsCapEnabled then applyCap(state.fpsCapValue) end
    end
    local _,_,setter=createToggle("FPS Unlock / Custom Cap",nextOrder(),true,function(on)
        state.fpsCapEnabled=on
        if on then readValue() else applyCap(240) end
    end)
    state.setFPSCapEnabled=setter
    -- Apply the default immediately; createToggle reflects its default visually
    -- but intentionally does not invoke callbacks during construction.
    setter(true)
    addCleanup(function() if state.fpsCapEnabled then applyCap(240) end end)
end
state.initializeFPSUnlock()

-- IY Anti-Lag, made reversible. We disable effects rather than deleting them
-- and retain only the original properties required for restoration.
sectionLabel("Performance", nextOrder())
local antiLagSnapshots = {}
local antiLagEnvironment = nil

local function optimizeInstance(item)
    if not state.antiLagEnabled or antiLagSnapshots[item] then return end
    if item:IsA("BasePart") then
        antiLagSnapshots[item] = { "BasePart", item.CastShadow, item.Material, item.Reflectance }
        item.CastShadow = false
        item.Material = Enum.Material.Plastic
        item.Reflectance = 0
    elseif item:IsA("Decal") or item:IsA("Texture") then
        antiLagSnapshots[item] = { "Visual", item.Transparency }
        item.Transparency = 1
    elseif item:IsA("ParticleEmitter") or item:IsA("Trail") or item:IsA("Beam")
        or item:IsA("Smoke") or item:IsA("Fire") or item:IsA("Sparkles") then
        antiLagSnapshots[item] = { "Enabled", item.Enabled }
        item.Enabled = false
    elseif item:IsA("ForceField") then
        antiLagSnapshots[item] = { "Visible", item.Visible }
        item.Visible = false
    elseif item:IsA("PostEffect") then
        antiLagSnapshots[item] = { "Enabled", item.Enabled }
        item.Enabled = false
    end
end

local function enableAntiLag()
    if antiLagEnvironment then return end
    local terrain = workspace:FindFirstChildWhichIsA("Terrain")
    local originalQuality = nil
    pcall(function() originalQuality = settings().Rendering.QualityLevel end)
    antiLagEnvironment = {
        terrain = terrain,
        water = terrain and { terrain.WaterWaveSize, terrain.WaterWaveSpeed,
            terrain.WaterReflectance, terrain.WaterTransparency } or nil,
        globalShadows = Lighting.GlobalShadows,
        fogStart = Lighting.FogStart,
        fogEnd = Lighting.FogEnd,
        quality = originalQuality,
    }
    if terrain then
        terrain.WaterWaveSize = 0
        terrain.WaterWaveSpeed = 0
        terrain.WaterReflectance = 0
        terrain.WaterTransparency = 1
    end
    Lighting.GlobalShadows = false
    Lighting.FogStart = 9e9
    Lighting.FogEnd = 9e9
    pcall(function() settings().Rendering.QualityLevel = 1 end)
    task.spawn(function()
        local count = 0
        for _, root in ipairs({ workspace, Lighting }) do
            for _, item in ipairs(root:GetDescendants()) do
                if not state.antiLagEnabled then return end
                optimizeInstance(item)
                count = count + 1
                if count % 500 == 0 then task.wait() end
            end
        end
    end)
end

local function disableAntiLag()
    for item, values in pairs(antiLagSnapshots) do
        if item.Parent then
            pcall(function()
                if values[1] == "BasePart" then
                    item.CastShadow, item.Material, item.Reflectance = values[2], values[3], values[4]
                elseif values[1] == "Visual" then
                    item.Transparency = values[2]
                elseif values[1] == "Enabled" then
                    item.Enabled = values[2]
                elseif values[1] == "Visible" then
                    item.Visible = values[2]
                end
            end)
        end
    end
    table.clear(antiLagSnapshots)
    local saved = antiLagEnvironment
    antiLagEnvironment = nil
    if saved then
        if saved.terrain and saved.terrain.Parent and saved.water then
            saved.terrain.WaterWaveSize = saved.water[1]
            saved.terrain.WaterWaveSpeed = saved.water[2]
            saved.terrain.WaterReflectance = saved.water[3]
            saved.terrain.WaterTransparency = saved.water[4]
        end
        Lighting.GlobalShadows = saved.globalShadows
        Lighting.FogStart = saved.fogStart
        Lighting.FogEnd = saved.fogEnd
        if saved.quality ~= nil then
            pcall(function() settings().Rendering.QualityLevel = saved.quality end)
        end
    end
end

createToggle("Anti-Lag Mode", nextOrder(), false, function(on)
    state.antiLagEnabled = on
    if on then enableAntiLag() else disableAntiLag() end
end)
local antiLagInfo = rowFrame(nextOrder(), 26)
create("TextLabel", {
    Size = UDim2.new(1, 0, 1, 0), BackgroundTransparency = 1,
    Text = "Low quality, effects off, simpler materials",
    TextColor3 = Color3.fromRGB(125, 115, 155), TextSize = 10,
    Font = Enum.Font.Gotham, TextXAlignment = Enum.TextXAlignment.Left,
    TextWrapped = true, Parent = antiLagInfo,
})
track(workspace.DescendantAdded:Connect(function(item)
    if state.antiLagEnabled then task.defer(optimizeInstance, item) end
end))
track(Lighting.DescendantAdded:Connect(function(item)
    if state.antiLagEnabled then task.defer(optimizeInstance, item) end
end))
addCleanup(function()
    state.antiLagEnabled = false
    disableAntiLag()
end)

-- ════════════════════════════════════════════════════════════
--  SECTION 1 ─ HIP HEIGHT  (Slider + TextBox)
-- ════════════════════════════════════════════════════════════
useCategory("Player")
sectionLabel("Hip Height", nextOrder())

local hipRow = rowFrame(nextOrder())

local hipSlider = create("Frame", {
    Size              = UDim2.new(0.6, 0, 0, 6),
    Position          = UDim2.new(0, 0, 0.5, -3),
    BackgroundColor3  = Color3.fromRGB(50, 50, 65),
    BorderSizePixel   = 0,
    Parent            = hipRow,
})
create("UICorner", { CornerRadius = UDim.new(1, 0), Parent = hipSlider })

local hipFill = create("Frame", {
    Size              = UDim2.new(0.5, 0, 1, 0),
    BackgroundColor3  = Color3.fromRGB(130, 90, 230),
    BorderSizePixel   = 0,
    Parent            = hipSlider,
})
create("UICorner", { CornerRadius = UDim.new(1, 0), Parent = hipFill })

local hipBox = styledBox(hipRow, {
    Size     = UDim2.new(0, 55, 0, 24),
    Position = UDim2.new(1, -55, 0.5, -12),
    Text     = "0",
})

local HIP_MIN, HIP_MAX = -100, 200

local function setHipHeight(value, applyToCharacter)
    value = math.clamp(value, HIP_MIN, HIP_MAX)
    hipBox.Text = string.format("%.2f", value):gsub("%.?0+$", "")
    hipFill.Size = UDim2.new((value - HIP_MIN) / (HIP_MAX - HIP_MIN), 0, 1, 0)
    if applyToCharacter == false then return end
    local char = LocalPlayer.Character
    if char then
        local humanoid = char:FindFirstChildOfClass("Humanoid")
        if humanoid then
            humanoid.HipHeight = value
        end
    end
end

local draggingHip = false
hipSlider.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        draggingHip = true
    end
end)
UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        draggingHip = false
    end
end)
UserInputService.InputChanged:Connect(function(input)
    if draggingHip and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
        local rel = math.clamp((input.Position.X - hipSlider.AbsolutePosition.X) / hipSlider.AbsoluteSize.X, 0, 1)
        setHipHeight(HIP_MIN + rel * (HIP_MAX - HIP_MIN))
    end
end)

hipBox.FocusLost:Connect(function()
    local num = tonumber(hipBox.Text)
    if num then setHipHeight(num) else hipBox.Text = "0" end
end)

-- Display the game's real value without mutating it during Lucid startup.
local initialCharacter = LocalPlayer.Character
local initialHumanoid = initialCharacter and initialCharacter:FindFirstChildOfClass("Humanoid")
local originalHipHeight = initialHumanoid and initialHumanoid.HipHeight or 0
setHipHeight(originalHipHeight, false)

-- ════════════════════════════════════════════════════════════
--  SECTION 2 ─ WALKSPEED  (TextBox + Lock toggle)
-- ════════════════════════════════════════════════════════════
sectionLabel("WalkSpeed", nextOrder())

local wsRow = rowFrame(nextOrder())

create("TextLabel", {
    Size = UDim2.new(0, 48, 1, 0), BackgroundTransparency = 1,
    Text = "Speed:", TextColor3 = Color3.fromRGB(210,210,220),
    TextSize = 13, Font = Enum.Font.Gotham,
    TextXAlignment = Enum.TextXAlignment.Left, Parent = wsRow,
})

local wsBox = styledBox(wsRow, {
    Size     = UDim2.new(0, 65, 0, 24),
    Position = UDim2.new(0, 50, 0.5, -12),
    Text     = "16",
})

create("TextLabel", {
    Size = UDim2.new(0, 35, 1, 0), Position = UDim2.new(0, 125, 0, 0),
    BackgroundTransparency = 1, Text = "Lock:",
    TextColor3 = Color3.fromRGB(210,210,220), TextSize = 13,
    Font = Enum.Font.Gotham, TextXAlignment = Enum.TextXAlignment.Left,
    Parent = wsRow,
})

local walkspeedConnection = nil
local applyingWalkspeed = false

local function applyWalkSpeed(value)
    value = tonumber(value)
    if not value or value ~= value or value == math.huge or value == -math.huge then
        wsBox.Text = tostring(state.walkspeedValue)
        return false
    end
    state.walkspeedValue = value
    wsBox.Text = tostring(value)
    local char = LocalPlayer.Character
    local humanoid = char and char:FindFirstChildOfClass("Humanoid")
    if humanoid then
        applyingWalkspeed = true
        pcall(function() humanoid.WalkSpeed = value end)
    applyingWalkspeed = false
    end
    return true
end

local function bindWalkSpeedHumanoid(humanoid)
    if walkspeedConnection then
        walkspeedConnection:Disconnect()
        walkspeedConnection = nil
    end
    if not humanoid then return end
    walkspeedConnection = humanoid:GetPropertyChangedSignal("WalkSpeed"):Connect(function()
        if state.walkspeedLocked and not applyingWalkspeed
            and humanoid.WalkSpeed ~= state.walkspeedValue then
            applyingWalkspeed = true
            pcall(function() humanoid.WalkSpeed = state.walkspeedValue end)
            applyingWalkspeed = false
        end
    end)
end

addCleanup(function()
    if walkspeedConnection then walkspeedConnection:Disconnect() end
    walkspeedConnection = nil
end)

local wsToggle, wsGetLocked, wsSetLocked = createInlineToggle(wsRow, false)
toggleRegistry["Lock WalkSpeed"]=wsSetLocked
activeFeatures["Lock WalkSpeed"]=false
wsToggle(function(on)
    state.walkspeedLocked = on
    activeFeatures["Lock WalkSpeed"]=on; refreshFeatureStatus()
    local char = LocalPlayer.Character
    local humanoid = char and char:FindFirstChildOfClass("Humanoid")
    bindWalkSpeedHumanoid(humanoid)
    applyWalkSpeed(wsBox.Text)
end)

wsBox.FocusLost:Connect(function(_enterPressed)
    applyWalkSpeed(wsBox.Text)
end)

-- ════════════════════════════════════════════════════════════
--  SECTION 3 ─ JUMP HEIGHT  (TextBox + Lock toggle)
-- ════════════════════════════════════════════════════════════
sectionLabel("Jump Height", nextOrder())
do
    local jumping=Enum.HumanoidStateType.Jumping
    local enabled=false
    local humanoid,original,changed
    local function restore()
        if changed then changed:Disconnect(); changed=nil end
        if humanoid and humanoid.Parent then humanoid:SetStateEnabled(jumping,original) end
        humanoid=nil
    end
    local function bind(character)
        local target=character:FindFirstChildOfClass("Humanoid") or character:WaitForChild("Humanoid",5)
        if not enabled or character~=LocalPlayer.Character or not target or not target:IsA("Humanoid") or target==humanoid then return end
        restore()
        humanoid=target
        original=target:GetStateEnabled(jumping)
        changed=target.StateEnabledChanged:Connect(function(kind,allowed)
            if enabled and humanoid==target and kind==jumping and not allowed then
                original=false
                if not target:GetStateEnabled(jumping) then target:SetStateEnabled(jumping,true) end
            end
        end)
        target:SetStateEnabled(jumping,true)
    end
    createToggle("Enable Jumping",nextOrder(),false,function(on)
        enabled=on
        if on and LocalPlayer.Character then bind(LocalPlayer.Character)
        elseif not on then restore() end
    end)
    track(LocalPlayer.CharacterAdded:Connect(function(character) if enabled then bind(character) end end))
    track(LocalPlayer.CharacterRemoving:Connect(function(character)
        if humanoid and humanoid.Parent==character then restore() end
    end))
    addCleanup(function() enabled=false; restore() end)
end

local jhRow = rowFrame(nextOrder())

create("TextLabel", {
    Size = UDim2.new(0, 48, 1, 0), BackgroundTransparency = 1,
    Text = "Height:", TextColor3 = Color3.fromRGB(210,210,220),
    TextSize = 13, Font = Enum.Font.Gotham,
    TextXAlignment = Enum.TextXAlignment.Left, Parent = jhRow,
})

local jhBox = styledBox(jhRow, {
    Size     = UDim2.new(0, 65, 0, 24),
    Position = UDim2.new(0, 50, 0.5, -12),
    Text     = "7.2",
})

create("TextLabel", {
    Size = UDim2.new(0, 35, 1, 0), Position = UDim2.new(0, 125, 0, 0),
    BackgroundTransparency = 1, Text = "Lock:",
    TextColor3 = Color3.fromRGB(210,210,220), TextSize = 13,
    Font = Enum.Font.Gotham, TextXAlignment = Enum.TextXAlignment.Left,
    Parent = jhRow,
})

local jhToggle, jhGetLocked, jhSetLocked = createInlineToggle(jhRow, false)
toggleRegistry["Lock Jump Height"]=jhSetLocked
activeFeatures["Lock Jump Height"]=false
jhToggle(function(on)
    activeFeatures["Lock Jump Height"]=on; refreshFeatureStatus()
    -- Always read the current box value when toggling
    local num = tonumber(jhBox.Text)
    if num then
        state.jumpHeightValue = math.clamp(num,0,100)
    end
    jhBox.Text=tostring(state.jumpHeightValue)
    state.jumpHeightLocked = on
    if not on then return end
    -- Apply immediately
    local char = LocalPlayer.Character
    if char then
        local h = char:FindFirstChildOfClass("Humanoid")
        if h then
            h.UseJumpPower = false
            h.JumpHeight = state.jumpHeightValue
        end
    end
end)

jhBox.FocusLost:Connect(function()
    local num = tonumber(jhBox.Text)
    if num then
        num=math.clamp(num,0,100)
        state.jumpHeightValue = num
        jhBox.Text=tostring(num)
        local char = LocalPlayer.Character
        if char then
            local h = char:FindFirstChildOfClass("Humanoid")
            if h then
                h.UseJumpPower = false
                h.JumpHeight = num
            end
        end
    else
        jhBox.Text = tostring(state.jumpHeightValue)
    end
end)

-- ════════════════════════════════════════════════════════════
--  SECTION 4 ─ COORDINATES  (X, Y, Z boxes + Copy + Teleport)
-- ════════════════════════════════════════════════════════════
useCategory("Teleport & Coordinates")
sectionLabel("Coordinate Grabber", nextOrder())

-- Live display row
local coordLiveRow = rowFrame(nextOrder(), 20)
local coordLiveLabel = create("TextLabel", {
    Size = UDim2.new(1, 0, 1, 0), BackgroundTransparency = 1,
    Text = "X: 0  Y: 0  Z: 0", TextColor3 = Color3.fromRGB(160, 160, 180),
    TextSize = 11, Font = Enum.Font.Gotham,
    TextXAlignment = Enum.TextXAlignment.Left, Parent = coordLiveRow,
})

-- Edit row: single X, Y, Z paste box
local coordEditRow = rowFrame(nextOrder(), 28)

local coordBox = styledBox(coordEditRow, {
    Size = UDim2.new(1, 0, 0, 22), Position = UDim2.new(0, 0, 0.5, -11),
    Text = "0, 0, 0", PlaceholderText = "x, y, z",
})

-- Track whether user has edited the coord box so live update doesn't overwrite
local coordEdited = false

coordBox.FocusLost:Connect(function()
    -- Lock the box value if the user typed/pasted something
    local str = coordBox.Text:match("^%s*(.-)%s*$")
    if str ~= "" then
        coordEdited = true
    end
end)

-- Helper to parse the single coord box
local function parseCoordinates(text)
    local str = text:match("^%s*(.-)%s*$")
    if not str or str == "" then return nil, nil, nil end
    -- Try comma-separated: "x, y, z"
    local number = "([%+%-]?%d*%.?%d+)"
    local x, y, z = str:match("^" .. number .. "%s*,%s*" .. number .. "%s*,%s*" .. number .. "$")
    -- Fallback to space-separated: "x y z"
    if not x then
        x, y, z = str:match("^" .. number .. "%s+" .. number .. "%s+" .. number .. "$")
    end
    return tonumber(x), tonumber(y), tonumber(z)
end

-- Buttons row: Copy + Teleport
local coordBtnRow = rowFrame(nextOrder(), 28)

local function coordButton(text, xPos, color)
    local btn = create("TextButton", {
        Size                   = UDim2.new(0, 85, 0, 24),
        Position               = UDim2.new(0, xPos, 0.5, -12),
        BackgroundColor3       = color,
        BackgroundTransparency = 0.2,
        Text                   = text,
        TextColor3             = Color3.fromRGB(240, 240, 255),
        TextSize               = 12,
        Font                   = Enum.Font.GothamSemibold,
        BorderSizePixel        = 0,
        Parent                 = coordBtnRow,
    })
    create("UICorner", { CornerRadius = UDim.new(0, 6), Parent = btn })
    return btn
end

local copyBtn = coordButton("Copy", 0, Color3.fromRGB(55, 50, 80))
local tpBtn   = coordButton("Teleport", 95, Color3.fromRGB(70, 40, 120))

state.copyCurrentCoordinates=function()
    local character=LocalPlayer.Character
    local root=character and character:FindFirstChild("HumanoidRootPart")
    if not root then return false,"Character position unavailable" end
    local copy=type(setclipboard)=="function" and setclipboard or toclipboard
    if type(copy)~="function" then return false,"Clipboard unavailable" end
    local pos=root.Position
    local coordinates=string.format("%.2f, %.2f, %.2f",pos.X,pos.Y,pos.Z)
    local ok,result=pcall(copy,coordinates)
    if not ok or result==false then return false,"Could not copy coordinates" end
    return true,"Coordinates copied: "..coordinates
end
copyBtn.MouseButton1Click:Connect(function()
    local ok,message=state.copyCurrentCoordinates()
    copyBtn.Text=ok and "Copied!" or "Copy failed"
    if not ok then notifyLucid("Coordinates",message,Color3.fromRGB(235,175,70)) end
    task.delay(1.2,function() if copyBtn.Parent then copyBtn.Text="Copy" end end)
end)

do
    local pending=setmetatable({},{__mode="k"})
    state.goToCoordinates=function(text)
        local x,y,z=parseCoordinates(text)
        if not x or not y or not z or math.abs(x)==math.huge or math.abs(y)==math.huge or math.abs(z)==math.huge then
            return false,"Use go X, Y, Z"
        end
        local character=LocalPlayer.Character
        local root=character and character:FindFirstChild("HumanoidRootPart")
        if not root then return false,"Character position unavailable" end
        local previous=pending[root]
        local request={anchored=root.Anchored}
        if previous then request.anchored=previous.anchored end
        pending[root]=request
        root.Anchored=true
        task.delay(0.1,function()
            if pending[root]~=request then return end
            pending[root]=nil
            if root.Parent then root.Anchored=request.anchored end
        end)
        root.CFrame=CFrame.new(x,y,z)
        return true,string.format("Teleported to %.2f, %.2f, %.2f",x,y,z)
    end
end
tpBtn.MouseButton1Click:Connect(function()
    local ok,message=state.goToCoordinates(coordBox.Text)
    tpBtn.Text=ok and "Done!" or "Teleport failed"
    if not ok then notifyLucid("Coordinates",message,Color3.fromRGB(235,175,70)) end
    task.delay(1.2,function() if tpBtn.Parent then tpBtn.Text="Teleport" end end)
    -- Clear edited flag so live update resumes
    coordEdited = false
end)

-- TeleportGUI B, integrated: two reusable coordinate presets with one-click
-- capture and teleport. Inputs accept comma- or space-separated coordinates.
sectionLabel("Teleport Presets", nextOrder())
local function createTeleportPreset(name)
    local row = rowFrame(nextOrder(), 58)
    create("TextLabel", {
        Size = UDim2.new(0, 48, 0, 22), BackgroundTransparency = 1,
        Text = name .. ":", TextColor3 = Color3.fromRGB(190, 180, 220),
        TextSize = 12, Font = Enum.Font.GothamSemibold,
        TextXAlignment = Enum.TextXAlignment.Left, Parent = row,
    })
    local box = styledBox(row, {
        Size = UDim2.new(1, -52, 0, 22), Position = UDim2.new(0, 52, 0, 0),
        Text = "", PlaceholderText = "x, y, z",
    })
    local grab = create("TextButton", {
        Size = UDim2.new(0.48, 0, 0, 25), Position = UDim2.new(0, 0, 0, 30),
        BackgroundColor3 = Color3.fromRGB(50, 50, 75), BorderSizePixel = 0,
        Text = "Grab Current", TextColor3 = Color3.fromRGB(220, 215, 240),
        TextSize = 11, Font = Enum.Font.GothamSemibold, Parent = row,
    })
    local go = create("TextButton", {
        Size = UDim2.new(0.48, 0, 0, 25), Position = UDim2.new(0.52, 0, 0, 30),
        BackgroundColor3 = Color3.fromRGB(75, 50, 160), BorderSizePixel = 0,
        Text = "Teleport", TextColor3 = Color3.fromRGB(235, 230, 255),
        TextSize = 11, Font = Enum.Font.GothamSemibold, Parent = row,
    })
    create("UICorner", { CornerRadius = UDim.new(0, 5), Parent = grab })
    create("UICorner", { CornerRadius = UDim.new(0, 5), Parent = go })

    grab.MouseButton1Click:Connect(function()
        local char = LocalPlayer.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        if root then
            local p = root.Position
            box.Text = string.format("%.2f, %.2f, %.2f", p.X, p.Y, p.Z)
            grab.Text = "Captured"
            task.delay(1, function() if grab.Parent then grab.Text = "Grab Current" end end)
        end
    end)
    go.MouseButton1Click:Connect(function()
        local text = box.Text:match("^%s*(.-)%s*$")
        local x, y, z = text:match("([%+%-]?%d*%.?%d+)%s*,%s*([%+%-]?%d*%.?%d+)%s*,%s*([%+%-]?%d*%.?%d+)")
        if not x then
            x, y, z = text:match("([%+%-]?%d*%.?%d+)%s+([%+%-]?%d*%.?%d+)%s+([%+%-]?%d*%.?%d+)")
        end
        local char = LocalPlayer.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        if root and x and y and z then
            root.CFrame = CFrame.new(tonumber(x), tonumber(y), tonumber(z))
            go.Text = "Done"
        else
            go.Text = "Invalid coords"
        end
        task.delay(1.2, function() if go.Parent then go.Text = "Teleport" end end)
    end)
end

createTeleportPreset("Point A")
createTeleportPreset("Point B")

-- ════════════════════════════════════════════════════════════
--  SECTION 5 ─ NOCLIP TOGGLE
-- ════════════════════════════════════════════════════════════
useCategory("Player")
sectionLabel("Noclip", nextOrder())

local noclipCollisionState = {}
local function restoreNoclipCollisions()
    for part, canCollide in pairs(noclipCollisionState) do
        if part.Parent then part.CanCollide = canCollide end
    end
    table.clear(noclipCollisionState)
end

local _, fireNoclip = createToggle("Noclip", nextOrder(), false, function(on)
    state.noclipEnabled = on
    if not on then restoreNoclipCollisions() end
end)
addCleanup(restoreNoclipCollisions)

-- Pair-specific player ghosting: never change avatar/map CanCollide or groups.
do
local function initializePlayerCollisionDisabler()
    local enabled,pending,generation=false,false,0
    local folder,folderLink
    local records,owners,edges,listeners={},{},{},{}
    local schedule=function() end
    sectionLabel("Player Collision",nextOrder())
    local toggleOrder=nextOrder()
    local status=create("TextLabel",{Size=UDim2.new(1,0,0,32),BackgroundTransparency=1,
        Text="Off — keeps floor/wall collision; not weapon immunity.",TextWrapped=true,
        TextColor3=Color3.fromRGB(165,180,195),TextSize=10,Font=Enum.Font.Gotham,
        TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=nextOrder(),Parent=currentSection})
    local function disconnectAll(links)
        for _,link in pairs(links) do link:Disconnect() end
        table.clear(links)
    end
    local function clearCharacter(record)
        disconnectAll(record.charLinks)
        for part,link in pairs(record.parts) do link:Disconnect(); if owners[part]==record then owners[part]=nil end end
        table.clear(record.parts); record.character=nil
    end
    local function valid(part)
        local record=owners[part]
        return record and record.character and record.player.Character==record.character
            and part.Parent and part:IsDescendantOf(record.character) and record.character:IsDescendantOf(workspace)
    end
    local function reconcile()
        if not folder or folder.Parent~=workspace then
            if folderLink then folderLink:Disconnect() end
            if folder then folder:Destroy() end
            table.clear(edges)
            folder=Instance.new("Folder"); folder.Name="LucidPlayerCollision"; folder.Parent=workspace
            folderLink=folder.AncestryChanged:Connect(schedule)
        end
        for localPart,peers in pairs(edges) do
            for otherPart,constraint in pairs(peers) do
                if not valid(localPart) or not valid(otherPart) or not constraint.Parent
                    or owners[localPart].player~=LocalPlayer or owners[otherPart].player==LocalPlayer then
                    constraint:Destroy(); peers[otherPart]=nil
                end
            end
            if not next(peers) then edges[localPart]=nil end
        end
        local ownParts,otherParts={},{}
        for part,record in pairs(owners) do
            if part.CanCollide and valid(part) then
                table.insert(record.player==LocalPlayer and ownParts or otherParts,part)
            end
        end
        for _,localPart in ipairs(ownParts) do
            local peers=edges[localPart] or {}; edges[localPart]=peers
            for _,otherPart in ipairs(otherParts) do
                if not peers[otherPart] then
                    local constraint=Instance.new("NoCollisionConstraint")
                    constraint.Name="LucidPlayerPair"; constraint.Part0=localPart; constraint.Part1=otherPart
                    constraint.Enabled=true; constraint.Parent=folder; peers[otherPart]=constraint
                end
            end
        end
        local count=0; for _,peers in pairs(edges) do for _ in pairs(peers) do count+=1 end end
        status.Text=records[LocalPlayer] and records[LocalPlayer].character
            and ("Local player collision disabled — "..count.." pair links. Floors/walls unchanged.")
            or "Enabled — waiting for your character."
    end
    schedule=function()
        if not enabled or pending then return end
        pending=true; local token=generation
        task.defer(function()
            if not enabled or token~=generation then return end
            pending=false; reconcile()
        end)
    end
    local function bindCharacter(record,character)
        clearCharacter(record); record.character=character
        if not character then schedule(); return end
        local function add(part)
            if not part:IsA("BasePart") or record.parts[part] then return end
            owners[part]=record
            record.parts[part]=part:GetPropertyChangedSignal("CanCollide"):Connect(function()
                -- Keep existing links when collision is temporarily off (Noclip,
                -- animation/controller changes), avoiding destroy/recreate churn.
                if part.CanCollide then schedule() end
            end)
            schedule()
        end
        table.insert(record.charLinks,character.DescendantAdded:Connect(add))
        table.insert(record.charLinks,character.DescendantRemoving:Connect(function(part)
            if record.parts[part] then
                record.parts[part]:Disconnect(); record.parts[part]=nil
                if owners[part]==record then owners[part]=nil end
                schedule()
            end
        end))
        table.insert(record.charLinks,character.AncestryChanged:Connect(schedule))
        for _,part in ipairs(character:GetDescendants()) do add(part) end
        schedule()
    end
    local function bindPlayer(player)
        if records[player] then return end
        local record={player=player,parts={},charLinks={},playerLinks={}}; records[player]=record
        table.insert(record.playerLinks,player.CharacterAdded:Connect(function(character) bindCharacter(record,character) end))
        table.insert(record.playerLinks,player.CharacterRemoving:Connect(function(character)
            if record.character==character then bindCharacter(record,nil) end
        end))
        bindCharacter(record,player.Character)
    end
    local function removePlayer(player)
        local record=records[player]; if not record then return end
        clearCharacter(record); disconnectAll(record.playerLinks); records[player]=nil; schedule()
    end
    local function setEnabled(on)
        if enabled==on then return end
        enabled=on; generation+=1; pending=false
        if on then
            table.insert(listeners,Players.PlayerAdded:Connect(bindPlayer))
            table.insert(listeners,Players.PlayerRemoving:Connect(removePlayer))
            for _,player in ipairs(Players:GetPlayers()) do bindPlayer(player) end
            schedule()
        else
            disconnectAll(listeners)
            for player in pairs(records) do removePlayer(player) end
            table.clear(owners); table.clear(edges)
            if folderLink then folderLink:Disconnect(); folderLink=nil end
            if folder then folder:Destroy(); folder=nil end
            status.Text="Off — keeps floor/wall collision; not weapon immunity."
        end
    end
    createToggle("Disable Player Collision",toggleOrder,false,setEnabled)
    addCleanup(function() setEnabled(false) end)
end
initializePlayerCollisionDisabler()
end

sectionLabel("Anti-Fling", nextOrder())
createToggle("Enable Anti-Fling", nextOrder(), false, function(on)
    state.antiFlingEnabled = on
end)
local flingSettingsRow=rowFrame(nextOrder(),30)
local flingLinearBox=styledBox(flingSettingsRow,{Size=UDim2.new(0.5,-4,0,24),Text="250",PlaceholderText="Linear limit"})
local flingAngularBox=styledBox(flingSettingsRow,{Size=UDim2.new(0.5,-4,0,24),Position=UDim2.new(0.5,4,0,0),Text="100",PlaceholderText="Angular limit"})
flingLinearBox.FocusLost:Connect(function()
    state.antiFlingLinear=math.clamp(tonumber(flingLinearBox.Text) or state.antiFlingLinear,25,1000)
    flingLinearBox.Text=tostring(state.antiFlingLinear)
end)
flingAngularBox.FocusLost:Connect(function()
    state.antiFlingAngular=math.clamp(tonumber(flingAngularBox.Text) or state.antiFlingAngular,10,1000)
    flingAngularBox.Text=tostring(state.antiFlingAngular)
end)

-- ════════════════════════════════════════════════════════════
--  SECTION 5.5 ─ AIR WALK
-- ════════════════════════════════════════════════════════════
sectionLabel("Air Walk  (E up, Q down)", nextOrder())

local _, fireAirWalk = createToggle("Enable Air Walk", nextOrder(), false, function(on)
    state.airWalkEnabled = on
    if state.airWalkPlatformApi then state.airWalkPlatformApi.reset() end
end)
createToggle("Use Air Walk Platform", nextOrder(), false, function(on)
    state.airWalkPlatformMode = on
    if state.airWalkPlatformApi then state.airWalkPlatformApi.reset() end
end)
create("TextLabel", {Size=UDim2.new(1,0,0,36),BackgroundTransparency=1,
    Text="Platform gives you a solid floor. With Noclip on, Air Walk holds your height above the visible platform. E/Q changes height.",
    AutomaticSize=Enum.AutomaticSize.Y,
    TextColor3=Color3.fromRGB(165,180,195),TextSize=10,Font=Enum.Font.Gotham,
    TextWrapped=true,TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=nextOrder(),Parent=currentSection})

-- IY freeze used on self: anchor the character root and restore its prior
-- anchored state when disabled instead of blindly forcing it false.
sectionLabel("Freeze Self", nextOrder())
local function setSelfFrozen(on)
    if not on then
        local previousRoot = state.freezeRoot
        if previousRoot and previousRoot.Parent then
            previousRoot.Anchored = state.freezeWasAnchored
        end
        state.freezeEnabled = false
        state.freezeRoot = nil
        state.freezeWasAnchored = false
        return
    end

    local character = LocalPlayer.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    if not root then return end
    if state.freezeRoot ~= root then
        state.freezeRoot = root
        state.freezeWasAnchored = root.Anchored
    end
    state.freezeEnabled = true
    root.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
    root.AssemblyAngularVelocity = Vector3.new(0, 0, 0)
    root.Anchored = true
end

createToggle("Freeze Me", nextOrder(), false, setSelfFrozen)
addCleanup(function() setSelfFrozen(false) end)

createToggle("Mobile Freeze / Anti Push", nextOrder(), false, function(on)
    state.antiPushEnabled = on
    state.physicsBypass = false
    if state.antiPushStatusLabel then
        state.antiPushStatusLabel.Text=on and "Anti Push: checking character..." or "Anti Push: off"
    end
    if on and state.freezeEnabled and toggleRegistry["Freeze Me"] then
        toggleRegistry["Freeze Me"](false)
        notifyLucid("Compatibility manager","Freeze Me suspended because Anti-Push was enabled",Color3.fromRGB(235,175,70))
    end
    local character = LocalPlayer.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    if root then
        root.Anchored = false
        root.AssemblyAngularVelocity = Vector3.new(0, 0, 0)
    end
end)
state.antiPushStatusLabel=create("TextLabel",{
    Size=UDim2.new(1,0,0,18),BackgroundTransparency=1,Text="Anti Push: off",
    TextColor3=Color3.fromRGB(165,180,195),TextSize=10,Font=Enum.Font.Gotham,
    TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=nextOrder(),Parent=currentSection,
})
local antiPushStrengthButton=create("TextButton",{
    Size=UDim2.new(1,0,0,26),BackgroundColor3=Color3.fromRGB(54,46,76),BorderSizePixel=0,
    Text="Anti Push Strength: Normal",TextColor3=Color3.fromRGB(225,215,240),TextSize=11,
    Font=Enum.Font.GothamSemibold,LayoutOrder=nextOrder(),Parent=currentSection,
})
create("UICorner",{CornerRadius=UDim.new(0,6),Parent=antiPushStrengthButton})
antiPushStrengthButton.MouseButton1Click:Connect(function()
    local nextStrength={Light="Normal",Normal="Strict",Strict="Light"}
    state.antiPushStrength=nextStrength[state.antiPushStrength]
    antiPushStrengthButton.Text="Anti Push Strength: "..state.antiPushStrength
end)
create("TextLabel",{Size=UDim2.new(1,0,0,18),BackgroundTransparency=1,
    Text="Hold B to temporarily bypass physics protection",TextColor3=Color3.fromRGB(155,145,175),
    TextSize=10,Font=Enum.Font.Gotham,LayoutOrder=nextOrder(),Parent=currentSection})
track(UserInputService.InputBegan:Connect(function(input,processed)
    if not processed and input.KeyCode==Enum.KeyCode.B then state.physicsBypass=true end
end))
track(UserInputService.InputEnded:Connect(function(input)
    if input.KeyCode==Enum.KeyCode.B then state.physicsBypass=false end
end))

-- ════════════════════════════════════════════════════════════
--  SECTION 6 ─ INFINITE JUMP
-- ════════════════════════════════════════════════════════════
sectionLabel("Infinite Jump", nextOrder())

do
    local enabled,used=false,false
    local humanoid,landingConnection
    local lastRequest=-math.huge
    local function reset()
        if landingConnection then landingConnection:Disconnect(); landingConnection=nil end
        humanoid=nil; used=false; lastRequest=-math.huge
    end
    createToggle("Double Jump",nextOrder(),false,function(on)
        enabled=on
        if not on then reset() end
    end)
    track(LocalPlayer.CharacterRemoving:Connect(reset))
    track(UserInputService.JumpRequest:Connect(function()
        if not enabled then return end
        local character=LocalPlayer.Character
        local target=character and character:FindFirstChildOfClass("Humanoid")
        if not target then return end
        if humanoid~=target then
            reset()
            humanoid=target
            landingConnection=target:GetPropertyChangedSignal("FloorMaterial"):Connect(function()
                if target.FloorMaterial~=Enum.Material.Air then used=false end
            end)
        end
        local now=os.clock()
        local newPress=now-lastRequest>=0.1
        lastRequest=now
        if target.FloorMaterial~=Enum.Material.Air then used=false; return end
        if state.infJumpEnabled or used or not newPress or target.Health<=0 then return end
        local jumping=Enum.HumanoidStateType.Jumping
        local current=target:GetState()
        if (current~=jumping and current~=Enum.HumanoidStateType.Freefall) or not target:GetStateEnabled(jumping) then return end
        local root=target.RootPart
        if not root or root.Anchored then return end
        local speed=target.UseJumpPower and target.JumpPower or math.sqrt(2*workspace.Gravity*target.JumpHeight)
        if speed<=0 then return end
        used=true
        target:ChangeState(jumping)
        local velocity=root.AssemblyLinearVelocity
        root.AssemblyLinearVelocity=Vector3.new(velocity.X,math.max(velocity.Y,speed),velocity.Z)
    end))
    addCleanup(reset)
end

createToggle("Enable Inf. Jump", nextOrder(), false, function(on)
    state.infJumpEnabled = on
end)

-- IY-style: hook into JumpRequest with debounce (matches IY source lines 9789-9796)
local infJumpDebounce = false
track(UserInputService.JumpRequest:Connect(function()
    if state.infJumpEnabled and not infJumpDebounce then
        infJumpDebounce = true
        local char = LocalPlayer.Character
        if char then
            local h = char:FindFirstChildWhichIsA("Humanoid")
            if h then
                h:ChangeState(Enum.HumanoidStateType.Jumping)
            end
        end
        task.wait()
        infJumpDebounce = false
    end
end))

-- ════════════════════════════════════════════════════════════
--  SECTION 6.5 ─ MAX ZOOM DISTANCE
-- ════════════════════════════════════════════════════════════
sectionLabel("Max Zoom Distance", nextOrder())

local zoomRow = rowFrame(nextOrder())

create("TextLabel", {
    Size = UDim2.new(0, 48, 1, 0), BackgroundTransparency = 1,
    Text = "Zoom:", TextColor3 = Color3.fromRGB(210,210,220),
    TextSize = 13, Font = Enum.Font.Gotham,
    TextXAlignment = Enum.TextXAlignment.Left, Parent = zoomRow,
})

local zoomBox = styledBox(zoomRow, {
    Size     = UDim2.new(0, 90, 0, 24),
    Position = UDim2.new(0, 50, 0.5, -12),
    Text     = "128",
})

create("TextLabel", {
    Size = UDim2.new(0, 35, 1, 0), Position = UDim2.new(0, 150, 0, 0),
    BackgroundTransparency = 1, Text = "Lock:",
    TextColor3 = Color3.fromRGB(210,210,220), TextSize = 13,
    Font = Enum.Font.Gotham, TextXAlignment = Enum.TextXAlignment.Left,
    Parent = zoomRow,
})

local zoomToggle, zoomGetLocked, zoomSetLocked = createInlineToggle(zoomRow, false)
toggleRegistry["Lock Max Zoom"]=zoomSetLocked
activeFeatures["Lock Max Zoom"]=false
zoomToggle(function(on)
    state.maxZoomLocked = on
    activeFeatures["Lock Max Zoom"]=on; refreshFeatureStatus()
    if on then
        local num = tonumber(zoomBox.Text)
        if num then
            state.maxZoomValue = num
            LocalPlayer.CameraMaxZoomDistance = num
        end
    end
end)

zoomBox.FocusLost:Connect(function()
    local num = tonumber(zoomBox.Text)
    if num then
        state.maxZoomValue = num
        if state.maxZoomLocked then
            LocalPlayer.CameraMaxZoomDistance = num
        end
    else
        zoomBox.Text = tostring(state.maxZoomValue)
    end
end)

-- IY enableshiftlock: keep the Roblox Shift Lock option available even when a
-- game attempts to turn it off.
sectionLabel("Shift Lock", nextOrder())
createToggle("Enable Shift Lock Option", nextOrder(), false, function(on)
    state.shiftLockEnabled = on
    if on then
        pcall(function() LocalPlayer.DevEnableMouseLock = true end)
    end
end)
track(LocalPlayer:GetPropertyChangedSignal("DevEnableMouseLock"):Connect(function()
    if state.shiftLockEnabled then
        pcall(function() LocalPlayer.DevEnableMouseLock = true end)
    end
end))

-- Spin only the local character. Normal spin pauses whenever Roblox locks the
-- mouse to the center; spinsl continues through that Shift Lock state.
do
    local binding="LucidCharacterSpin"
    local mode=nil
    local speed=2 -- full turns per second; command range 0.5–25
    local spinningHumanoid=nil
    local savedAutoRotate=nil
    local function restoreAutoRotate()
        if spinningHumanoid and spinningHumanoid.Parent and savedAutoRotate~=nil then
            spinningHumanoid.AutoRotate=savedAutoRotate
        end
        spinningHumanoid=nil; savedAutoRotate=nil
    end
    local function step(dt)
        if not mode then return end
        local character=LocalPlayer.Character
        local humanoid=character and character:FindFirstChildOfClass("Humanoid")
        local root=character and character:FindFirstChild("HumanoidRootPart")
        if not humanoid or not root or humanoid.Health<=0 or humanoid.SeatPart
            or state.freecamEnabled or (mode=="normal"
                and UserInputService.MouseBehavior==Enum.MouseBehavior.LockCenter) then
            restoreAutoRotate()
            return
        end
        if spinningHumanoid~=humanoid then
            restoreAutoRotate()
            spinningHumanoid=humanoid
            savedAutoRotate=humanoid.AutoRotate
        end
        humanoid.AutoRotate=false
        -- Cap unusually long frames below half a turn to avoid aliasing into
        -- apparent stillness; at normal frame rates the selected rate is exact.
        root.CFrame=root.CFrame*CFrame.Angles(0,math.min(speed*2*math.pi*dt,math.rad(150)),0)
    end
    local function stop()
        mode=nil
        pcall(function() RunService:UnbindFromRenderStep(binding) end)
        restoreAutoRotate()
        return true,"Spin stopped"
    end
    state.spinApi={
        start=function(newMode,value)
            local input=tostring(value or ""):match("^%s*(.-)%s*$")
            if input:lower()=="off" then return stop() end
            if input~="" then
                local parsed=tonumber(input)
                if not parsed or parsed<0.5 or parsed>25 then
                    return false,"Speed must be between 0.5 and 25 turns/second"
                end
                speed=parsed
            end
            stop()
            mode=newMode
            local ok,err=pcall(function()
                RunService:BindToRenderStep(binding,Enum.RenderPriority.Character.Value+2,step)
            end)
            if not ok then stop(); return false,"Spin could not start: "..tostring(err) end
            return true,(newMode=="shiftlock" and "Shift-Lock spin" or "Spin")
                .." active at "..tostring(speed).." turns/s"
        end,
        stop=stop,
    }
    addCleanup(stop)
end

useCategory("Teleport & Coordinates")
sectionLabel("Click Teleport", nextOrder())
createToggle("Left Alt + Click TP", nextOrder(), true, function(on)
    state.clickTpEnabled = on
end)

local clickTpBusy = false
local function pointerInsidePanel()
    if not mainFrame.Visible then return false end
    local pointer = UserInputService:GetMouseLocation()
    local topLeft = mainFrame.AbsolutePosition
    local size = mainFrame.AbsoluteSize
    return pointer.X >= topLeft.X and pointer.X <= topLeft.X + size.X
        and pointer.Y >= topLeft.Y and pointer.Y <= topLeft.Y + size.Y
end

local function clearCharacterVelocity(character)
    for _, item in ipairs(character:GetDescendants()) do
        if item:IsA("BasePart") then
            pcall(function()
                item.AssemblyLinearVelocity = Vector3.zero
                item.AssemblyAngularVelocity = Vector3.zero
            end)
        end
    end
end

track(mouse.Button1Down:Connect(function()
    if not state.clickTpEnabled or clickTpBusy then return end
    if not UserInputService:IsKeyDown(Enum.KeyCode.LeftAlt) then return end
    if UserInputService:GetFocusedTextBox() or pointerInsidePanel() then return end
    if not mouse.Target then return end

    clickTpBusy = true
    task.spawn(function()
        pcall(function()
            local character = LocalPlayer.Character
            local humanoid = character and character:FindFirstChildOfClass("Humanoid")
            local root = character and character:FindFirstChild("HumanoidRootPart")
            if not character or not root then return end

            if humanoid and humanoid.SeatPart then
                humanoid.Sit = false
                task.wait(0.1)
                if character ~= LocalPlayer.Character or not root.Parent then return end
            end

            local hitPosition = mouse.Hit.Position
            local previous = root.Position
            local height = humanoid and humanoid.HipHeight > 0 and (humanoid.HipHeight + 1) or 4
            local facing = CFrame.new(hitPosition, Vector3.new(previous.X, hitPosition.Y, previous.Z))
                * CFrame.Angles(0, math.pi, 0)
            root.CFrame = facing + Vector3.new(0, height, 0)
            clearCharacterVelocity(character)
        end)
        clickTpBusy = false
    end)
end))

-- IY lighting commands, exposed as editable values instead of fixed toggles.
local originalFogEnd = Lighting.FogEnd

local function removePlayerLight()
    local char = LocalPlayer.Character
    if not char then return end
    for _, item in ipairs(char:GetDescendants()) do
        if item:IsA("PointLight") and item.Name == "LucidPlayerLight" then
            item:Destroy()
        end
    end
end

local function applyPlayerLight()
    removePlayerLight()
    if not state.playerLightEnabled then return end
    local char = LocalPlayer.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if not root then return end
    local light = create("PointLight", {
        Name = "LucidPlayerLight",
        Range = state.playerLightRange,
        Brightness = state.playerLightPower,
        Shadows = false,
        Parent = root,
    })
end

useCategory("Lighting")
sectionLabel("Fog End", nextOrder())
local fogRow = rowFrame(nextOrder(), 30)
local fogBox = styledBox(fogRow, {
    Size = UDim2.new(0.4, -4, 0, 24), Position = UDim2.new(0, 0, 0.5, -12),
    Text = tostring(Lighting.FogEnd), PlaceholderText = "FogEnd value",
})
local function lightingButton(parent, text, x, width, color)
    local button = create("TextButton", {
        Size = UDim2.new(width, -4, 0, 24), Position = UDim2.new(x, x==0 and 0 or 4, 0.5, -12),
        BackgroundColor3 = color, BorderSizePixel = 0, Text = text,
        TextColor3 = Color3.fromRGB(240, 235, 255), TextSize = 11,
        Font = Enum.Font.GothamSemibold, Parent = parent,
    })
    create("UICorner", { CornerRadius = UDim.new(0, 5), Parent = button })
    return button
end
local applyFogBtn = lightingButton(fogRow, "Apply", 0.4, 0.3, Color3.fromRGB(75, 50, 160))
local resetFogBtn = lightingButton(fogRow, "Reset", 0.7, 0.3, Color3.fromRGB(55, 50, 75))
applyFogBtn.MouseButton1Click:Connect(function()
    local value = tonumber(fogBox.Text)
    if value then
        Lighting.FogEnd = math.max(0, value)
        state.fogEndValue = Lighting.FogEnd
        fogBox.Text = tostring(Lighting.FogEnd)
        applyFogBtn.Text = "Applied"
    else
        applyFogBtn.Text = "Invalid"
    end
    task.delay(1, function() if applyFogBtn.Parent then applyFogBtn.Text = "Apply" end end)
end)
resetFogBtn.MouseButton1Click:Connect(function()
    Lighting.FogEnd = originalFogEnd
    state.fogEndValue = originalFogEnd
    fogBox.Text = tostring(originalFogEnd)
end)
createToggle("Lock FogEnd", nextOrder(), false, function(on)
    state.fogEndLocked = on
    if on then
        local value = tonumber(fogBox.Text)
        if value then state.fogEndValue = math.max(0, value) end
        Lighting.FogEnd = state.fogEndValue
        fogBox.Text = tostring(state.fogEndValue)
    end
end)

-- IY night sets ClockTime to 0. Lucid also offers a guarded lock so games that
-- continuously write daytime cannot immediately undo the client-side setting.
local originalClockTime = Lighting.ClockTime
local enforcingNight = false
local function applyNightTime()
    if enforcingNight then return end
    enforcingNight = true
    Lighting.ClockTime = state.nightClockTime
    enforcingNight = false
end

sectionLabel("Night / Clock Time", nextOrder())
local nightRow = rowFrame(nextOrder(), 30)
local clockBox = styledBox(nightRow, {
    Size = UDim2.new(0.4, -4, 0, 24), Position = UDim2.new(0, 0, 0.5, -12),
    Text = "0", PlaceholderText = "0-24",
})
local applyNightBtn = lightingButton(nightRow, "Apply", 0.4, 0.3, Color3.fromRGB(75, 50, 160))
local resetNightBtn = lightingButton(nightRow, "Reset", 0.7, 0.3, Color3.fromRGB(55, 50, 75))

applyNightBtn.MouseButton1Click:Connect(function()
    local value = tonumber(clockBox.Text)
    if value then
        -- ClockTime naturally wraps at 24; explicit modulo keeps the UI clear.
        state.nightClockTime = value % 24
        clockBox.Text = string.format("%.2f", state.nightClockTime)
        applyNightTime()
        applyNightBtn.Text = "Applied"
    else
        applyNightBtn.Text = "Invalid"
    end
    task.delay(1, function() if applyNightBtn.Parent then applyNightBtn.Text = "Apply" end end)
end)
resetNightBtn.MouseButton1Click:Connect(function()
    state.nightClockTime = originalClockTime
    clockBox.Text = string.format("%.2f", originalClockTime)
    applyNightTime()
end)

createToggle("Lock Selected Night Time", nextOrder(), false, function(on)
    state.nightLockEnabled = on
    if on then
        local value = tonumber(clockBox.Text)
        if value then state.nightClockTime = value % 24 end
        clockBox.Text = string.format("%.2f", state.nightClockTime)
        applyNightTime()
    end
end)

track(Lighting:GetPropertyChangedSignal("ClockTime"):Connect(function()
    if state.nightLockEnabled and not enforcingNight
        and math.abs(Lighting.ClockTime - state.nightClockTime) > 0.001 then
        applyNightTime()
    end
end))

sectionLabel("Player Light", nextOrder())
local lightRow = rowFrame(nextOrder(), 32)
create("TextLabel", {
    Size = UDim2.new(0.25, -5, 1, 0), BackgroundTransparency = 1,
    Text = "Radius", TextColor3 = Color3.fromRGB(210, 210, 220),
    TextSize = 11, Font = Enum.Font.Gotham, Parent = lightRow,
})
local lightRangeBox = styledBox(lightRow, {
    Size = UDim2.new(0.25, -5, 0, 24), Position = UDim2.new(0.25, 0, 0.5, -12), Text = "30",
})
create("TextLabel", {
    Size = UDim2.new(0.28, -5, 1, 0), Position = UDim2.new(0.5, 0, 0, 0),
    BackgroundTransparency = 1, Text = "Intensity", TextColor3 = Color3.fromRGB(210, 210, 220),
    TextSize = 11, Font = Enum.Font.Gotham, Parent = lightRow,
})
local lightPowerBox = styledBox(lightRow, {
    Size = UDim2.new(0.22, 0, 0, 24), Position = UDim2.new(0.78, 0, 0.5, -12), Text = "5",
})
local function readLightSettings()
    local radius = tonumber(lightRangeBox.Text)
    local power = tonumber(lightPowerBox.Text)
    if radius then state.playerLightRange = math.max(radius, 0) end
    if power then state.playerLightPower = math.max(power, 0) end
    lightRangeBox.Text = tostring(state.playerLightRange)
    lightPowerBox.Text = tostring(state.playerLightPower)
end
local lightActions = rowFrame(nextOrder(), 30)
local applyLightBtn = lightingButton(lightActions, "Apply Light", 0, 0.5, Color3.fromRGB(75, 50, 160))
local removeLightBtn = lightingButton(lightActions, "Remove Light", 0.5, 0.5, Color3.fromRGB(70, 45, 60))
applyLightBtn.MouseButton1Click:Connect(function()
    readLightSettings()
    state.playerLightEnabled = true
    applyPlayerLight()
    applyLightBtn.Text = "Applied"
    task.delay(1, function() if applyLightBtn.Parent then applyLightBtn.Text = "Apply Light" end end)
end)
removeLightBtn.MouseButton1Click:Connect(function()
    state.playerLightEnabled = false
    removePlayerLight()
end)
lightRangeBox.FocusLost:Connect(readLightSettings)
lightPowerBox.FocusLost:Connect(readLightSettings)

addCleanup(function()
    state.nightLockEnabled = false
    Lighting.ClockTime = originalClockTime
    Lighting.FogEnd = originalFogEnd
    state.playerLightEnabled = false
    removePlayerLight()
end)

-- ════════════════════════════════════════════════════════════
--  SECTION 7 ─ ANTI-AFK TOGGLE
-- ════════════════════════════════════════════════════════════
useCategory("Automation")
sectionLabel("Protection Status", nextOrder())
local antiAfkRow = rowFrame(nextOrder(), 24)
create("TextLabel", {
    Size = UDim2.new(1, 0, 1, 0), BackgroundTransparency = 1,
    Text = "Anti-AFK  ON", TextColor3 = Color3.fromRGB(80, 225, 125),
    TextSize = 13, Font = Enum.Font.GothamBold,
    TextXAlignment = Enum.TextXAlignment.Left, Parent = antiAfkRow,
})

-- ════════════════════════════════════════════════════════════
--  SECTION 7 ─ AUTOCLICK modes + Keybind
-- ════════════════════════════════════════════════════════════
do
    sectionLabel("Mouse",nextOrder())
    local mode=0
    local names={[0]="Off","Mouse 1 (Left)","Mouse 2 (Right)","Both"}
    local held={}
    local focused=true
    local selector=create("TextButton",{Size=UDim2.new(1,0,0,28),BackgroundColor3=Color3.fromRGB(54,46,76),
        BorderSizePixel=0,Text="Mouse Hold: Off",TextColor3=Color3.fromRGB(225,215,240),TextSize=11,
        Font=Enum.Font.GothamSemibold,LayoutOrder=nextOrder(),Parent=currentSection})
    create("UICorner",{CornerRadius=UDim.new(0,6),Parent=selector})
    local function viaVirtualInput(index,down,pointer)
        VirtualInputManager:SendMouseButtonEvent(pointer.X,pointer.Y,index-1,down,game,0)
    end
    local function viaVirtualUser(index,down,pointer)
        local camera=workspace.CurrentCamera
        local frame=camera and camera.CFrame or CFrame.new()
        VirtualUser:CaptureController()
        local send=index==1 and (down and VirtualUser.Button1Down or VirtualUser.Button1Up)
            or (down and VirtualUser.Button2Down or VirtualUser.Button2Up)
        send(VirtualUser,pointer,frame)
    end
    local function viaExecutor(index,down)
        local press,release
        if index==1 then press,release=mouse1press,mouse1release
        else press,release=mouse2press,mouse2release end
        if type(press)~="function" or type(release)~="function" then return false end
        if type(isrbxactive)=="function" and not isrbxactive() then return false end
        if down then return press() end
        return release()
    end
    local function sendInput(send,index,down,pointer)
        local ok,result=pcall(send,index,down,pointer)
        return ok and result~=false
    end
    local function startHold(index,pointer)
        for _,send in ipairs({viaVirtualInput,viaExecutor,viaVirtualUser}) do
            if sendInput(send,index,true,pointer) then held[index]=send; return true end
        end
    end
    local function isSelected(index) return mode==index or mode==3 end
    local function pointerOverSelector(pointer)
        local item=selector
        while item and item:IsA("GuiObject") do
            if not item.Visible then return false end
            item=item.Parent
        end
        if not screenGui.Enabled then return false end
        if not screenGui.IgnoreGuiInset then pointer-=game:GetService("GuiService"):GetGuiInset() end
        local position,size=selector.AbsolutePosition,selector.AbsoluteSize
        return pointer.X>=position.X and pointer.X<position.X+size.X
            and pointer.Y>=position.Y and pointer.Y<position.Y+size.Y
    end
    local function refresh()
        local pointer=UserInputService:GetMouseLocation()
        local blocked=mode~=0 and (pointerOverSelector(pointer) or (state.mouseHoldOverGui and state.mouseHoldOverGui(pointer.X,pointer.Y)))
        local waiting=false
        for index=1,2 do
            local send=held[index]
            local selected=isSelected(index)
            if send and (not focused or not selected) then
                held[index]=nil
                if not sendInput(send,index,false,pointer) then held[index]=send end
            elseif not send and selected and focused then
                if blocked then waiting=true
                elseif not startHold(index,pointer) then
                    state.setMouseHoldMode(0)
                    notifyLucid("Mouse Hold","Mouse input is unavailable",Color3.fromRGB(235,175,70))
                    return
                end
            end
        end
        selector.Text="Mouse Hold: "..names[mode]..(waiting and " • Move off UI" or "")
    end
    state.setMouseHoldMode=function(value)
        mode=value
        activeFeatures["Hold Mouse 1"]=isSelected(1)
        activeFeatures["Hold Mouse 2"]=isSelected(2)
        refreshFeatureStatus()
        refresh()
    end
    for index,label in ipairs({"Hold Mouse 1","Hold Mouse 2"}) do
        toggleRegistry[label]=function(on)
            local selected=isSelected(index)
            if on~=selected then state.setMouseHoldMode(mode+(on and index or -index)) end
        end
    end
    selector.Activated:Connect(function()
        state.setMouseHoldMode((mode+1)%4)
    end)
    track(UserInputService.InputEnded:Connect(function(input)
        local kind=input.UserInputType
        local index=kind==Enum.UserInputType.MouseButton1 and 1 or (kind==Enum.UserInputType.MouseButton2 and 2 or nil)
        if not index or not held[index] or not isSelected(index) then return end
        -- The physical button-up can clear an injected hold on the same button.
        held[index]=nil
        task.defer(function() if screenGui.Parent and isSelected(index) then refresh() end end)
    end))
    track(UserInputService.InputChanged:Connect(function(input)
        if (mode~=0 or next(held)) and input.UserInputType==Enum.UserInputType.MouseMovement then refresh() end
    end))
    track(UserInputService.WindowFocusReleased:Connect(function()
        focused=false
        state.setMouseHoldMode(0)
    end))
    track(UserInputService.WindowFocused:Connect(function() focused=true; refresh() end))
    addCleanup(function() state.setMouseHoldMode(0) end)
end

sectionLabel("AutoClick", nextOrder())
local _, acFireToggle = createToggle("Enable AutoClick", nextOrder(), false, function(on)
    state.autoclickEnabled = on
end)
local autoclickModeButton=create("TextButton",{Size=UDim2.new(1,0,0,28),BackgroundColor3=Color3.fromRGB(54,46,76),
    BorderSizePixel=0,Text="AutoClick Mode: Hybrid",TextColor3=Color3.fromRGB(225,215,240),TextSize=11,
    Font=Enum.Font.GothamSemibold,LayoutOrder=nextOrder(),Parent=currentSection})
create("UICorner",{CornerRadius=UDim.new(0,6),Parent=autoclickModeButton})
autoclickModeButton.MouseButton1Click:Connect(function()
    local nextMode={Hybrid="Mouse",Mouse="Tool",Tool="Center",Center="Hybrid"}
    state.autoclickMode=nextMode[state.autoclickMode] or "Hybrid"
    autoclickModeButton.Text="AutoClick Mode: "..state.autoclickMode
end)
createToggle("AutoClick Avoid GUI Buttons",nextOrder(),true,function(on)
    state.autoclickAvoidGui=on
end)
local autoclickIntervalRow=rowFrame(nextOrder(),28)
create("TextLabel",{Size=UDim2.new(1,-88,1,0),BackgroundTransparency=1,Text="Interval (ms, min 1)",
    TextColor3=Color3.fromRGB(190,180,205),TextSize=11,Font=Enum.Font.Gotham,
    TextXAlignment=Enum.TextXAlignment.Left,Parent=autoclickIntervalRow})
local autoclickIntervalBox=styledBox(autoclickIntervalRow,{Size=UDim2.new(0,80,0,24),Position=UDim2.new(1,-80,0.5,-12),
    Text="1",PlaceholderText="1 ms"})
autoclickIntervalBox.FocusLost:Connect(function()
    local milliseconds=math.clamp(tonumber(autoclickIntervalBox.Text) or state.autoclickInterval*1000,1,60000)
    state.autoclickInterval=milliseconds/1000
    autoclickIntervalBox.Text=string.format("%.3g",milliseconds)
end)

-- Keybind row
local acBindRow = rowFrame(nextOrder())

create("TextLabel", {
    Size = UDim2.new(0, 55, 1, 0), BackgroundTransparency = 1,
    Text = "Keybind:", TextColor3 = Color3.fromRGB(210,210,220),
    TextSize = 13, Font = Enum.Font.Gotham,
    TextXAlignment = Enum.TextXAlignment.Left, Parent = acBindRow,
})

local acBindBtn = create("TextButton", {
    Size                   = UDim2.new(1, -118, 0, 24),
    Position               = UDim2.new(0, 60, 0.5, -12),
    BackgroundColor3       = Color3.fromRGB(55, 50, 80),
    BackgroundTransparency = 0.2,
    Text                   = "Click to bind",
    TextColor3             = Color3.fromRGB(200, 190, 240),
    TextSize               = 12,
    Font                   = Enum.Font.GothamSemibold,
    BorderSizePixel        = 0,
    Parent                 = acBindRow,
})
create("UICorner", { CornerRadius = UDim.new(0, 6), Parent = acBindBtn })
create("UIStroke", { Color = Color3.fromRGB(90, 60, 180), Thickness = 1, Parent = acBindBtn })

-- Clear bind button
local acClearBtn = create("TextButton", {
    Size                   = UDim2.new(0, 50, 0, 24),
    Position               = UDim2.new(1, -50, 0.5, -12),
    BackgroundColor3       = Color3.fromRGB(80, 40, 40),
    BackgroundTransparency = 0.3,
    Text                   = "Clear",
    TextColor3             = Color3.fromRGB(220, 160, 160),
    TextSize               = 11,
    Font                   = Enum.Font.GothamSemibold,
    BorderSizePixel        = 0,
    Parent                 = acBindRow,
})
create("UICorner", { CornerRadius = UDim.new(0, 6), Parent = acClearBtn })

local acBoundKey = nil         -- Enum.KeyCode or Enum.UserInputType value
local acBoundType = nil        -- "key" or "mouse"
local acListening = false      -- true while waiting for input

acBindBtn.MouseButton1Click:Connect(function()
    acListening = true
    acBindBtn.Text = "Press any key..."
    acBindBtn.BackgroundColor3 = Color3.fromRGB(90, 60, 180)
end)

acClearBtn.MouseButton1Click:Connect(function()
    acBoundKey = nil
    acBoundType = nil
    acListening = false
    acBindBtn.Text = "Click to bind"
    acBindBtn.BackgroundColor3 = Color3.fromRGB(55, 50, 80)
end)

-- Listen for keybind assignment AND keybind press
-- Binding capture accepts focused input; an active bind ignores processed input.
track(UserInputService.InputBegan:Connect(function(input, processed)
    local isKey = input.UserInputType == Enum.UserInputType.Keyboard
    local isMouse = input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.MouseButton2
        or input.UserInputType == Enum.UserInputType.MouseButton3

    if not isKey and not isMouse then return end

    -- Binding capture is deliberate; normal binds should not fire while typing.
    if processed and not acListening then return end

    -- ── Listening mode: assign whatever was pressed ──
    if acListening then
        -- Don't let RightAlt be bound (used for GUI toggle)
        if isKey and input.KeyCode == Enum.KeyCode.RightAlt then return end

        if isKey then
            acBoundKey  = input.KeyCode
            acBoundType = "key"
            acBindBtn.Text = "[ " .. input.KeyCode.Name .. " ]"
        else
            acBoundKey  = input.UserInputType
            acBoundType = "mouse"
            local names = {
                [Enum.UserInputType.MouseButton1] = "Mouse1",
                [Enum.UserInputType.MouseButton2] = "Mouse2",
                [Enum.UserInputType.MouseButton3] = "Mouse3",
            }
            acBindBtn.Text = "[ " .. (names[input.UserInputType] or "Mouse") .. " ]"
        end

        acListening = false
        acBindBtn.BackgroundColor3 = Color3.fromRGB(55, 50, 80)
        return
    end

    -- ── Trigger mode: fire toggle when bound input is pressed ──
    if acBoundKey then
        if acBoundType == "key" and isKey and input.KeyCode == acBoundKey then
            acFireToggle()
        elseif acBoundType == "mouse" and isMouse and input.UserInputType == acBoundKey then
            acFireToggle()
        end
    end
end))

-- ════════════════════════════════════════════════════════════
--  REJOIN BUTTON
-- ════════════════════════════════════════════════════════════
useCategory("Servers")
local rejoinRow = rowFrame(nextOrder(), 32)

local rejoinBtn = create("TextButton", {
    Size                   = UDim2.new(1, 0, 0, 28),
    BackgroundColor3       = Color3.fromRGB(70, 40, 120),
    BackgroundTransparency = 0.2,
    Text                   = "Rejoin Server",
    TextColor3             = Color3.fromRGB(240, 240, 255),
    TextSize               = 13,
    Font                   = Enum.Font.GothamSemibold,
    BorderSizePixel        = 0,
    Parent                 = rejoinRow,
})
create("UICorner", { CornerRadius = UDim.new(0, 6), Parent = rejoinBtn })
create("UIStroke", { Color = Color3.fromRGB(90, 60, 180), Thickness = 1, Parent = rejoinBtn })

-- IY-style rejoin (source: admin.lua lines 6876-6885)
local function rejoinServer()
    if rejoinBtn and rejoinBtn.Parent then rejoinBtn.Text = "Rejoining..." end
    local PlaceId = game.PlaceId
    local JobId = game.JobId
    if #Players:GetPlayers() <= 1 then
        -- Solo server: kick and teleport fresh
        LocalPlayer:Kick("\nRejoining...")
        task.wait()
        pcall(function()
            TeleportService:Teleport(PlaceId, LocalPlayer)
        end)
    else
        -- Multiplayer: rejoin same server instance
        pcall(function()
            TeleportService:TeleportToPlaceInstance(PlaceId, JobId, LocalPlayer)
        end)
    end
end
state.rejoinServer=rejoinServer
rejoinBtn.MouseButton1Click:Connect(rejoinServer)

-- ════════════════════════════════════════════════════════════
--  PRIVATE SERVER JOIN
-- ════════════════════════════════════════════════════════════
sectionLabel("Private Server", nextOrder())

local psRow = rowFrame(nextOrder(), 28)

local psBox = styledBox(psRow, {
    Size            = UDim2.new(1, -75, 0, 24),
    Position        = UDim2.new(0, 0, 0.5, -12),
    Text            = "",
    PlaceholderText = "Paste server link...",
})

local psBtn = create("TextButton", {
    Size                   = UDim2.new(0, 65, 0, 24),
    Position               = UDim2.new(1, -65, 0.5, -12),
    BackgroundColor3       = Color3.fromRGB(70, 40, 120),
    BackgroundTransparency = 0.2,
    Text                   = "Join",
    TextColor3             = Color3.fromRGB(240, 240, 255),
    TextSize               = 12,
    Font                   = Enum.Font.GothamSemibold,
    BorderSizePixel        = 0,
    Parent                 = psRow,
})
create("UICorner", { CornerRadius = UDim.new(0, 6), Parent = psBtn })
create("UIStroke", { Color = Color3.fromRGB(90, 60, 180), Thickness = 1, Parent = psBtn })

psBtn.MouseButton1Click:Connect(function()
    local link = psBox.Text
    if link == "" then return end

    -- Extract the code from the share link
    -- Format: https://www.roblox.com/share?code=XXXXX&type=Server
    local code = link:match("code=([^&]+)")
    if not code then
        psBtn.Text = "Bad link"
        task.delay(1.5, function() psBtn.Text = "Join" end)
        return
    end

    psBtn.Text = "Joining..."
    local PlaceId = game.PlaceId

    -- Try TeleportToPrivateServer with the share code
    local success = pcall(function()
        TeleportService:TeleportToPrivateServer(PlaceId, code, {LocalPlayer})
    end)

    if not success then
        -- Fallback: try regular Teleport with code as teleportData
        local success2 = pcall(function()
            TeleportService:Teleport(PlaceId, LocalPlayer, { privateServerCode = code })
        end)

        if not success2 then
            psBtn.Text = "Failed"
            task.delay(1.5, function() psBtn.Text = "Join" end)
        end
    end
end)

-- IY goto, grouped with Lucid's other character/location teleport tools.
local gotoApi={}
state.yellowHighlightApi={}
state.pinkHighlightApi={}
state.pinkHighlightNames={}
state.blackHighlightApi={}
state.blackHighlightNames={}
state.orangeHighlightApi={}
state.orangeHighlightNames={}
local function initializeTeleportAndESP()
useCategory("Teleport & Coordinates")
local teleportCategory=categories["Teleport & Coordinates"]
local detachGotoRow=rowFrame(nextOrder(),30)
local detachGotoButton=create("TextButton",{Size=UDim2.new(1,0,0,26),BackgroundColor3=Color3.fromRGB(65,52,95),
    BorderSizePixel=0,Text="Detach Go To Window",TextColor3=Color3.fromRGB(235,225,250),
    TextSize=11,Font=Enum.Font.GothamSemibold,Parent=detachGotoRow})
create("UICorner",{CornerRadius=UDim.new(0,6),Parent=detachGotoButton})
local gotoAttachedHost=create("Frame",{Size=UDim2.new(1,0,0,0),AutomaticSize=Enum.AutomaticSize.Y,
    BackgroundTransparency=1,LayoutOrder=nextOrder(),Parent=currentSection})
local gotoTools=create("Frame",{Size=UDim2.new(1,0,0,0),AutomaticSize=Enum.AutomaticSize.Y,
    BackgroundTransparency=1,Parent=gotoAttachedHost})
create("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,7),Parent=gotoTools})
currentSection=gotoTools
sectionLabel("Go To Player", nextOrder())
local gotoRow = rowFrame(nextOrder(), 30)
local gotoBox = styledBox(gotoRow, {
    Size = UDim2.new(1, -100, 0, 24), Position = UDim2.new(0, 0, 0.5, -12),
    Text = "", PlaceholderText = "Username or display name",
})
local gotoBtn = create("TextButton", {
    Size = UDim2.new(0, 90, 0, 24), Position = UDim2.new(1, -90, 0.5, -12),
    BackgroundColor3 = Color3.fromRGB(75, 50, 160), BorderSizePixel = 0,
    Text = "Go To", TextColor3 = Color3.fromRGB(240, 235, 255),
    TextSize = 11, Font = Enum.Font.GothamSemibold, Parent = gotoRow,
})
create("UICorner", { CornerRadius = UDim.new(0, 5), Parent = gotoBtn })

local function findGotoPlayer(query)
    query = tostring(query or ""):match("^%s*(.-)%s*$"):lower()
    if query == "" then return state.targetPlayerName and Players:FindFirstChild(state.targetPlayerName) or nil end
    local candidates = {}
    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer then table.insert(candidates, player) end
    end
    for _, player in ipairs(candidates) do
        if player.Name:lower() == query or player.DisplayName:lower() == query then return player end
    end
    for _, player in ipairs(candidates) do
        if player.Name:lower():sub(1, #query) == query
            or player.DisplayName:lower():sub(1, #query) == query then return player end
    end
    for _, player in ipairs(candidates) do
        if player.Name:lower():find(query, 1, true)
            or player.DisplayName:lower():find(query, 1, true) then return player end
    end
    return nil
end
gotoApi.find=findGotoPlayer
gotoApi.box=gotoBox

local gotoBusy = false
local gotoOffset=Vector3.new(state.gotoOffsetX,state.gotoOffsetY,state.gotoOffsetZ)
local previousTeleportCFrame=nil
local recentGotoPlayers={}
local refreshRecentGoto
local gotoOffsetRow=rowFrame(nextOrder(),28)
create("TextLabel",{Size=UDim2.new(0,78,1,0),BackgroundTransparency=1,Text="Offset X,Y,Z",
    TextColor3=Color3.fromRGB(185,175,205),TextSize=10,Font=Enum.Font.Gotham,
    TextXAlignment=Enum.TextXAlignment.Left,Parent=gotoOffsetRow})
local gotoOffsetBox=styledBox(gotoOffsetRow,{Size=UDim2.new(1,-84,0,24),Position=UDim2.new(0,84,0.5,-12),Text="3, 1, 0"})
gotoApi.setOffset=function(x,y,z)
    gotoOffset=Vector3.new(x,y,z)
    state.gotoOffsetX,state.gotoOffsetY,state.gotoOffsetZ=x,y,z
    gotoOffsetBox.Text=string.format("%g, %g, %g",x,y,z)
end
gotoOffsetBox.FocusLost:Connect(function()
    local x,y,z=gotoOffsetBox.Text:match("^%s*([%+%-%.%d]+)%s*,%s*([%+%-%.%d]+)%s*,%s*([%+%-%.%d]+)%s*$")
    if tonumber(x) and tonumber(y) and tonumber(z) then
        gotoApi.setOffset(tonumber(x),tonumber(y),tonumber(z))
    end
    gotoOffsetBox.Text=string.format("%g, %g, %g",gotoOffset.X,gotoOffset.Y,gotoOffset.Z)
end)
local forwardBackRow=rowFrame(nextOrder(),50)
create("TextLabel",{Size=UDim2.new(1,-70,0,22),BackgroundTransparency=1,
    Text="Forward / Back studs",TextColor3=Color3.fromRGB(185,175,205),TextSize=10,
    Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,Parent=forwardBackRow})
local forwardBackBox=styledBox(forwardBackRow,{Size=UDim2.new(0,62,0,24),
    Position=UDim2.new(1,-62,0,0),Text="1"})
local forwardBackSlider=create("Frame",{Size=UDim2.new(1,-4,0,14),Position=UDim2.new(0,2,0,32),
    BackgroundColor3=Color3.fromRGB(50,50,65),BorderSizePixel=0,Active=true,Parent=forwardBackRow})
create("UICorner",{CornerRadius=UDim.new(1,0),Parent=forwardBackSlider})
local forwardBackFill=create("Frame",{Size=UDim2.new(0,0,1,0),
    BackgroundColor3=Color3.fromRGB(130,90,230),BorderSizePixel=0,Parent=forwardBackSlider})
create("UICorner",{CornerRadius=UDim.new(1,0),Parent=forwardBackFill})
local function setForwardBackStuds(value)
    local numeric=tonumber(value)
    if not numeric then
        forwardBackBox.Text=string.format("%g",state.gotoForwardBackStuds)
        return
    end
    numeric=math.floor(math.clamp(numeric,0.5,100)*10+0.5)/10
    state.gotoForwardBackStuds=numeric
    forwardBackBox.Text=string.format("%g",numeric)
    forwardBackFill.Size=UDim2.new((numeric-0.5)/99.5,0,1,0)
end
gotoApi.setForwardBackStuds=setForwardBackStuds
local draggingForwardBack=false
local function updateForwardBackFromInput(input)
    local width=math.max(forwardBackSlider.AbsoluteSize.X,1)
    local ratio=math.clamp((input.Position.X-forwardBackSlider.AbsolutePosition.X)/width,0,1)
    setForwardBackStuds(0.5+ratio*99.5)
end
track(forwardBackSlider.InputBegan:Connect(function(input)
    if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
        draggingForwardBack=true
        updateForwardBackFromInput(input)
    end
end))
track(UserInputService.InputChanged:Connect(function(input)
    if draggingForwardBack and (input.UserInputType==Enum.UserInputType.MouseMovement
        or input.UserInputType==Enum.UserInputType.Touch) then updateForwardBackFromInput(input) end
end))
track(UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
        draggingForwardBack=false
    end
end))
forwardBackBox.FocusLost:Connect(function() setForwardBackStuds(forwardBackBox.Text) end)
setForwardBackStuds(state.gotoForwardBackStuds)
local function computeGotoCFrame(targetRootPart,offset,direction,allowHeadSit)
    local targetCF=targetRootPart.CFrame
    local px=math.abs(offset.X)
    if px<0.01 then px=3 end
    if direction=="Right" then
        return targetCF*CFrame.new(px,0,0)
    elseif direction=="Left" then
        return targetCF*CFrame.new(-px,0,0)
    elseif direction=="Head Sit" and allowHeadSit then
        local targetCharacter=targetRootPart.Parent
        local targetHead=targetCharacter and targetCharacter:FindFirstChild("Head")
        if targetHead then
            -- Stay centered on the head. Head-local height follows tilt/roll;
            -- facing follows head yaw when the actual Head part rotates.
            local headCF=targetHead.CFrame
            local rootPosition=(headCF*CFrame.new(0,targetHead.Size.Y*0.5+1.05,0)).Position
            local headLook=headCF.LookVector
            local flatLook=Vector3.new(headLook.X,0,headLook.Z)
            if flatLook.Magnitude<0.001 then
                local rootLook=targetCF.LookVector
                flatLook=Vector3.new(rootLook.X,0,rootLook.Z)
            end
            if flatLook.Magnitude<0.001 then flatLook=Vector3.new(0,0,-1) end
            return CFrame.lookAt(rootPosition,rootPosition+flatLook.Unit)
        end
        return targetCF*CFrame.new(0,3.05,0)
    elseif direction=="Snowboard" and allowHeadSit then
        -- Stay flat below the target's feet and inherit their horizontal
        -- facing, making the local avatar act like a moving snowboard.
        return targetCF*CFrame.new(0,-3.1,0)*CFrame.Angles(math.rad(90),0,0)
    elseif direction=="Down" then
        return targetCF*CFrame.new(0,-px,0)
    elseif direction=="Forward" then
        return targetCF*CFrame.new(0,0,-state.gotoForwardBackStuds)
    elseif direction=="Backwards" then
        return targetCF*CFrame.new(0,0,state.gotoForwardBackStuds)
    elseif direction=="In" then
        return targetCF
    end
    -- Head Sit is loop-only. A normal Go To uses the original custom offset
    -- when Head Sit is selected instead of leaving the player seated in midair.
    return targetRootPart:GetPivot()+offset
end
local function goToRequestedPlayer()
    if gotoBusy then return end
    local target = gotoApi.find(gotoApi.box.Text)
    local targetCharacter = target and target.Character
    local targetRoot = targetCharacter and targetCharacter:FindFirstChild("HumanoidRootPart")
    if not targetRoot then
        gotoBtn.Text = "Not found"
        task.delay(1.2, function() if gotoBtn.Parent then gotoBtn.Text = "Go To" end end)
        return
    end
    gotoBusy = true
    task.spawn(function()
        local character = LocalPlayer.Character
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        local root = character and character:FindFirstChild("HumanoidRootPart")
        if root then
            if humanoid and humanoid.SeatPart then
                humanoid.Sit = false
                task.wait(0.1)
            end
            if root.Parent and targetRoot.Parent then
                previousTeleportCFrame=root.CFrame
                root.CFrame=computeGotoCFrame(targetRoot,gotoOffset,state.loopGotoDirection,false)
                clearCharacterVelocity(character)
                for index=#recentGotoPlayers,1,-1 do
                    if recentGotoPlayers[index]==target.Name then table.remove(recentGotoPlayers,index) end
                end
                table.insert(recentGotoPlayers,1,target.Name)
                while #recentGotoPlayers>6 do table.remove(recentGotoPlayers) end
                if refreshRecentGoto then refreshRecentGoto() end
                gotoBtn.Text = "Done"
            end
        end
        task.delay(1, function() if gotoBtn.Parent then gotoBtn.Text = "Go To" end end)
        gotoBusy = false
    end)
end

gotoBtn.MouseButton1Click:Connect(goToRequestedPlayer)
registerFavorite("Go To Player",goToRequestedPlayer,gotoBtn)
gotoBox.FocusLost:Connect(function(enterPressed)
    if enterPressed then goToRequestedPlayer() end
end)
local returnRow=rowFrame(nextOrder(),30)
local returnButtonWidth=math.min(260,math.max(64,52+#"Return to Previous Position"*6.6))
local returnButton=create("TextButton",{Size=UDim2.new(1,0,0,26),AnchorPoint=Vector2.new(0.5,0),
    Position=UDim2.fromScale(0.5,0),BackgroundColor3=Color3.fromRGB(62,52,92),
    BorderSizePixel=0,Text="Return to Previous Position",TextColor3=Color3.fromRGB(235,230,245),
    TextSize=11,Font=Enum.Font.GothamSemibold,Parent=returnRow})
create("UICorner",{CornerRadius=UDim.new(0,6),Parent=returnButton})
create("UISizeConstraint",{MaxSize=Vector2.new(returnButtonWidth,26),Parent=returnButton})
local function returnPreviousPosition()
    local root=LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    if root and previousTeleportCFrame then
        local current=root.CFrame; root.CFrame=previousTeleportCFrame; previousTeleportCFrame=current
        clearCharacterVelocity(LocalPlayer.Character)
    else
        returnButton.Text="No previous position"; task.delay(1,function() if returnButton.Parent then returnButton.Text="Return to Previous Position" end end)
    end
end
returnButton.MouseButton1Click:Connect(returnPreviousPosition)
registerFavorite("Return Position",returnPreviousPosition,returnButton)
local recentGotoRow=create("Frame",{Size=UDim2.new(1,0,0,22),BackgroundTransparency=1,
    LayoutOrder=nextOrder(),Parent=currentSection})
local recentGotoTitle=create("TextLabel",{Size=UDim2.new(1,0,0,18),BackgroundTransparency=1,
    Text="Recent:",TextColor3=Color3.fromRGB(145,135,165),TextSize=10,Font=Enum.Font.Gotham,
    TextXAlignment=Enum.TextXAlignment.Left,Parent=recentGotoRow})
local recentGotoScroll=create("Frame",{Size=UDim2.new(1,0,0,43),Position=UDim2.new(0,0,0,19),
    BackgroundTransparency=1,BorderSizePixel=0,Parent=recentGotoRow})
create("UIGridLayout",{CellSize=UDim2.new(1/3,-3,0,20),CellPadding=UDim2.new(0,4,0,2),
    FillDirectionMaxCells=3,SortOrder=Enum.SortOrder.LayoutOrder,Parent=recentGotoScroll})
refreshRecentGoto=function()
    for _,child in ipairs(recentGotoScroll:GetChildren()) do
        if child:IsA("TextButton") then child:Destroy() end
    end
    recentGotoTitle.Text=#recentGotoPlayers>0 and "Recent:" or "Recent: none"
    recentGotoRow.Size=#recentGotoPlayers==0 and UDim2.new(1,0,0,22)
        or UDim2.new(1,0,0,#recentGotoPlayers>3 and 64 or 42)
    recentGotoScroll.Visible=#recentGotoPlayers>0
    for index,name in ipairs(recentGotoPlayers) do
        local playerName=name
        local button=create("TextButton",{Size=UDim2.new(1,0,0,20),BackgroundColor3=Color3.fromRGB(34,31,44),
            BorderSizePixel=0,Text=playerName,TextColor3=Color3.fromRGB(205,198,220),TextSize=9,
            TextTruncate=Enum.TextTruncate.AtEnd,Font=Enum.Font.Gotham,LayoutOrder=index,Parent=recentGotoScroll})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=button})
        button.MouseButton1Click:Connect(function()
            gotoBox.Text=playerName
            goToRequestedPlayer()
        end)
    end
end
refreshRecentGoto()

local targetLockRow=rowFrame(nextOrder(),28)
local targetLockStatus=create("TextLabel",{Size=UDim2.new(1,-116,1,0),BackgroundTransparency=1,
    Text="Target: none",TextColor3=Color3.fromRGB(165,155,185),TextSize=10,Font=Enum.Font.Gotham,
    TextXAlignment=Enum.TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd,Parent=targetLockRow})
local lockTargetButton=create("TextButton",{Size=UDim2.new(0,55,0,22),Position=UDim2.new(1,-112,0.5,-11),
    BackgroundColor3=Color3.fromRGB(55,48,78),BorderSizePixel=0,Text="Target",TextColor3=Color3.fromRGB(225,220,235),
    TextSize=9,Font=Enum.Font.GothamSemibold,Parent=targetLockRow})
local clearTargetButton=create("TextButton",{Size=UDim2.new(0,53,0,22),Position=UDim2.new(1,-53,0.5,-11),
    BackgroundColor3=Color3.fromRGB(75,42,52),BorderSizePixel=0,Text="Clear",TextColor3=Color3.fromRGB(235,215,220),
    TextSize=9,Font=Enum.Font.GothamSemibold,Parent=targetLockRow})
create("UICorner",{CornerRadius=UDim.new(0,5),Parent=lockTargetButton}); create("UICorner",{CornerRadius=UDim.new(0,5),Parent=clearTargetButton})
local function refreshTargetLock()
    local player=state.targetPlayerName and Players:FindFirstChild(state.targetPlayerName)
    targetLockStatus.Text=player and ("Target: "..player.Name.." ("..player.DisplayName..")") or "Target: none"
    if not player then state.targetPlayerName=nil end
end
local function setTargetLock(query)
    local player=findGotoPlayer(query)
    if not player or player==LocalPlayer then return false,"Player not found" end
    local previous=state.targetPlayerName
    state.targetPlayerName=player.Name; gotoBox.Text=player.Name; refreshTargetLock()
    state.pushUndo("Target lock",function() state.targetPlayerName=previous; refreshTargetLock() end)
    notifyLucid("Target locked",player.Name,Color3.fromRGB(75,210,120))
    return true,player.Name
end
local function clearTargetLock()
    local previous=state.targetPlayerName
    state.targetPlayerName=nil; refreshTargetLock()
    if previous then
        state.pushUndo("Clear target",function() state.targetPlayerName=previous; refreshTargetLock() end)
        notifyLucid("Target cleared",previous,Color3.fromRGB(215,105,115))
    end
end
lockTargetButton.MouseButton1Click:Connect(function() setTargetLock(gotoBox.Text) end)
clearTargetButton.MouseButton1Click:Connect(clearTargetLock)
gotoApi.setTarget=setTargetLock; gotoApi.clearTarget=clearTargetLock
track(Players.PlayerRemoving:Connect(function(player) if player.Name==state.targetPlayerName then clearTargetLock() end end))

-- Multi-target, local-only limb extension. Independently adapted from the
-- size/proximity behavior of AAPVdev's AXIOS LimbExtender; no external loaders,
-- property-spoofing hooks, ESP or separate UI are installed.
do
    state.hitboxSizeValue=15
    state.hitboxShrinkEnabled=true
    state.hitboxHeadEnabled=false
    state.hitboxTorsoEnabled=false
    state.hitboxRootEnabled=true
    local selectedPlayers={}
    local excludedUserIds={} -- Profile-backed All Players exceptions, keyed by stable UserId.
    local onlinePlayers={}
    local allPlayers=false
    local enabled=false
    local changedParts={}
    local heartbeat=nil
    local elapsed=0
    for _,player in ipairs(Players:GetPlayers()) do
        if player~=LocalPlayer then onlinePlayers[player]=true end
    end
    local function refreshUi()
        if state.refreshHitboxUi then state.refreshHitboxUi() end
    end
    local function restorePart(part)
        local original=changedParts[part]
        changedParts[part]=nil
        if part.Parent and original then
            pcall(function()
                for property,value in pairs(original) do part[property]=value end
            end)
        end
    end
    local function hasParts()
        return state.hitboxHeadEnabled or state.hitboxTorsoEnabled or state.hitboxRootEnabled
    end
    local function applyParts()
        local wanted={}
        if enabled then
            local function want(character,name)
                local part=character:FindFirstChild(name)
                if part and part:IsA("BasePart") then wanted[part]=true end
            end
            for player in pairs(allPlayers and onlinePlayers or selectedPlayers) do
                local character=onlinePlayers[player] and not (allPlayers and excludedUserIds[player.UserId])
                    and player.Character
                local humanoid=character and character:FindFirstChildOfClass("Humanoid")
                if character and humanoid and humanoid.Health>0 then
                    if state.hitboxHeadEnabled then want(character,"Head") end
                    if state.hitboxRootEnabled then want(character,"HumanoidRootPart") end
                    if state.hitboxTorsoEnabled then
                        -- R6 uses Torso; R15 has two torso sections.
                        want(character,"Torso"); want(character,"UpperTorso"); want(character,"LowerTorso")
                    end
                end
            end
        end
        for part in pairs(changedParts) do
            if not wanted[part] then restorePart(part) end
        end
        local size=math.clamp(tonumber(state.hitboxSizeValue) or 15,1,1000)
        local cubeSize=Vector3.new(size,size,size)
        local ourRoot=LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
        for part in pairs(wanted) do
            if not changedParts[part] then
                changedParts[part]={Size=part.Size,Transparency=part.Transparency,CanCollide=part.CanCollide,
                    Massless=part.Massless,RootPriority=part.RootPriority}
            end
            local targetSize=cubeSize
            if state.hitboxShrinkEnabled and ourRoot then
                local radius=size/2
                local minSquared=(radius*0.1)^2
                local maxSquared=(radius*1.5+5)^2
                local offset=part.Position-ourRoot.Position
                local fraction=math.sqrt(math.clamp((offset:Dot(offset)-minSquared)/(maxSquared-minSquared),0,1))
                targetSize=changedParts[part].Size:Lerp(cubeSize,fraction)
            end
            pcall(function()
                if (part.Size-targetSize).Magnitude>0.01 then part.Size=targetSize end
                if part.CanCollide then part.CanCollide=false end
                -- Preserve CanTouch/CanQuery; no touch simulation or remote hits.
                local massless=part.Name~="HumanoidRootPart"
                if part.Massless~=massless then part.Massless=massless end
                if massless and part.RootPriority~=-127 then part.RootPriority=-127 end
                if part.Transparency~=0.7 then part.Transparency=0.7 end
            end)
        end
    end
    local function disable()
        enabled=false
        if heartbeat then heartbeat:Disconnect(); heartbeat=nil end
        for part in pairs(changedParts) do restorePart(part) end
        refreshUi()
        return true,"All extended parts restored"
    end
    local function reconcile()
        if enabled and (not hasParts() or (not allPlayers and next(selectedPlayers)==nil)) then
            disable(); return
        end
        if enabled then applyParts() end
        refreshUi()
    end
    local function resolvePlayer(input)
        local query=tostring(input or ""):match("^%s*(.-)%s*$"):gsub("^@",""):lower()
        if query=="" then return nil,"Type or select a player name" end
        local displayMatches,prefixMatches,partialMatches={},{},{}
        for player in pairs(onlinePlayers) do
            local name,display=player.Name:lower(),player.DisplayName:lower()
            if name==query then return player end
            if display==query then table.insert(displayMatches,player) end
            if name:sub(1,#query)==query or display:sub(1,#query)==query then table.insert(prefixMatches,player) end
            if name:find(query,1,true) or display:find(query,1,true) then table.insert(partialMatches,player) end
        end
        local matches=#displayMatches>0 and displayMatches or (#prefixMatches>0 and prefixMatches or partialMatches)
        if #matches==1 then return matches[1] end
        return nil,#matches>1 and "Multiple matches — choose a player below" or "Player is not in this server"
    end
    state.hitboxApi={
        addTarget=function(input)
            local player,message=resolvePlayer(input)
            if not player then return false,message end
            selectedPlayers[player]=true; reconcile()
            return true,player.Name
        end,
        removeTarget=function(input)
            local player,message=resolvePlayer(input)
            if not player then return false,message end
            if not selectedPlayers[player] then return false,"Player is not in your target list" end
            selectedPlayers[player]=nil; reconcile()
            return true,player.Name
        end,
        clearTargets=function()
            table.clear(selectedPlayers); allPlayers=false; disable()
        end,
        addExcluded=function(input)
            local player,message=resolvePlayer(input)
            if not player then return false,message end
            excludedUserIds[player.UserId]=player.Name; reconcile()
            return true,player.Name
        end,
        removeExcluded=function(input)
            local query=tostring(input or ""):match("^%s*(.-)%s*$"):gsub("^@",""):lower()
            for userId,name in pairs(excludedUserIds) do
                if name:lower()==query then
                    excludedUserIds[userId]=nil; reconcile()
                    return true,name
                end
            end
            return false,"Player is not in your exclusion list"
        end,
        clearExcluded=function() table.clear(excludedUserIds); reconcile() end,
        getExcludedNames=function()
            local names={}
            for _,name in pairs(excludedUserIds) do table.insert(names,name) end
            table.sort(names,function(a,b) return a:lower()<b:lower() end)
            return names
        end,
        getExcludedEntries=function()
            local entries={}
            for userId,name in pairs(excludedUserIds) do
                table.insert(entries,{userId=userId,name=name})
            end
            table.sort(entries,function(a,b) return a.name:lower()<b.name:lower() end)
            return entries
        end,
        setExcludedEntries=function(entries)
            table.clear(excludedUserIds)
            if type(entries)=="table" then
                for _,entry in ipairs(entries) do
                    if type(entry)=="table" then
                        local userId,name=entry.userId,entry.name
                        if type(userId)=="number" and userId>0 and userId<math.huge and userId%1==0
                            and type(name)=="string" and #name>0 and #name<=20 and name:match("^[%w_]+$") then
                            excludedUserIds[userId]=name
                        end
                    end
                end
            end
            reconcile()
        end,
        setAll=function(value) allPlayers=value==true; reconcile() end,
        getAll=function() return allPlayers end,
        isEnabled=function() return enabled end,
        getNames=function()
            local names={}
            for player in pairs(selectedPlayers) do table.insert(names,player.Name) end
            table.sort(names,function(a,b) return a:lower()<b:lower() end)
            return names
        end,
        getTargetCount=function()
            local count=0
            for player in pairs(allPlayers and onlinePlayers or selectedPlayers) do
                if not allPlayers or not excludedUserIds[player.UserId] then count+=1 end
            end
            return count
        end,
        enable=function(input)
            local query=tostring(input or ""):match("^%s*(.-)%s*$")
            if query:lower()=="off" then return disable() end
            local name,sizeText=query:match("^(.-)%s+(%d+%.?%d*)$")
            local targetQuery=name or query
            local player,message
            local useAll=targetQuery:lower()=="all"
            if targetQuery~="" and not useAll then
                player,message=resolvePlayer(targetQuery)
                if not player then return false,message end
            end
            local size=sizeText and tonumber(sizeText) or state.hitboxSizeValue
            if not size or size~=size or size<1 or size>1000 then return false,"Size must be between 1 and 1000 studs" end
            if not hasParts() then return false,"Enable at least one part: Head, Torso or HumanoidRootPart" end
            if not player and not useAll and not allPlayers and next(selectedPlayers)==nil then
                return false,"Add a player to the list or enable All Players"
            end
            if useAll then allPlayers=true
            elseif player then selectedPlayers[player]=true; allPlayers=false end
            state.hitboxSizeValue=size; enabled=true
            applyParts()
            if not heartbeat then
                elapsed=0
                heartbeat=RunService.Heartbeat:Connect(function(dt)
                    elapsed+=dt
                    if elapsed>=0.125 then elapsed=0; applyParts() end
                end)
            end
            refreshUi()
            return true,"Local extender: "..(allPlayers and "All players" or (#state.hitboxApi.getNames()).." selected players").." ("..size.." studs)"
        end,
        disable=disable,
        update=function()
            local size=tonumber(state.hitboxSizeValue) or 15
            state.hitboxSizeValue=math.clamp(size==size and size or 15,1,1000)
            reconcile()
        end,
        resolvePlayer=resolvePlayer,
    }
    track(Players.PlayerAdded:Connect(function(player)
        if player~=LocalPlayer then onlinePlayers[player]=true; reconcile() end
    end))
    track(Players.PlayerRemoving:Connect(function(player)
        onlinePlayers[player]=nil; selectedPlayers[player]=nil; reconcile()
    end))
    addCleanup(disable)
end

local loopGotoTarget = nil
local loopGotoGeneration = 0
local fireLoopGoto
local setLoopGotoToggle
local recentLoopGotoPlayers={}
local refreshRecentLoopGoto
local loopGotoCollisionState={}
local loopGotoStableRoot=nil
local loopGotoRootWasAnchored=false
local loopGotoFreezeSuspended=false
local function syncHeadSitFreeze()
    local freezeSetter=toggleRegistry["Freeze Me"]
    if state.loopGotoEnabled and state.loopGotoDirection=="Head Sit" then
        if state.freezeEnabled and freezeSetter then
            loopGotoFreezeSuspended=true
            freezeSetter(false,true)
        end
    elseif loopGotoFreezeSuspended then
        loopGotoFreezeSuspended=false
        if freezeSetter then freezeSetter(true,true) end
    end
end
local function restoreLoopGotoStability()
    if loopGotoStableRoot and loopGotoStableRoot.Parent and not state.freezeEnabled then
        loopGotoStableRoot.Anchored=loopGotoRootWasAnchored
    end
    loopGotoStableRoot=nil
    for part,wasCollidable in pairs(loopGotoCollisionState) do
        if part.Parent and not state.noclipEnabled then part.CanCollide=wasCollidable end
    end
    table.clear(loopGotoCollisionState)
end
local function applyLoopGotoStability(character,root,anchorRoot)
    if loopGotoStableRoot~=root then
        restoreLoopGotoStability()
        loopGotoStableRoot=root; loopGotoRootWasAnchored=root.Anchored
    end
    for _,item in ipairs(character:GetDescendants()) do
        if item:IsA("BasePart") then
            if loopGotoCollisionState[item]==nil then loopGotoCollisionState[item]=item.CanCollide end
            item.CanCollide=false
        end
    end
    -- An anchored Head Sit only moves on this client; keep its assembly
    -- unanchored so the character's position can replicate to other players.
    if not state.freezeEnabled then root.Anchored=anchorRoot end
end

local loopGotoDirections = {"Right","Left","Head Sit","Snowboard","Down","Forward","Backwards","In"}
local _, loopGotoToggle, loopGotoSetter = createToggle("Loop Go To (uses player above)", nextOrder(), false, function(on)
    if on then
        local target = findGotoPlayer(gotoBox.Text)
        if not target then
            gotoBtn.Text = "Not found"
            task.delay(1.2, function() if gotoBtn.Parent then gotoBtn.Text = "Go To" end end)
            task.defer(function() if fireLoopGoto then fireLoopGoto() end end)
            return
        end
        loopGotoTarget = target
        for index=#recentLoopGotoPlayers,1,-1 do
            if recentLoopGotoPlayers[index]==target.Name then table.remove(recentLoopGotoPlayers,index) end
        end
        table.insert(recentLoopGotoPlayers,1,target.Name)
        while #recentLoopGotoPlayers>6 do table.remove(recentLoopGotoPlayers) end
        if refreshRecentLoopGoto then refreshRecentLoopGoto() end
        state.loopGotoEnabled = true
        syncHeadSitFreeze()
        loopGotoGeneration = loopGotoGeneration + 1
        local generation = loopGotoGeneration
        task.spawn(function()
            local character = LocalPlayer.Character
            local humanoid = character and character:FindFirstChildOfClass("Humanoid")
            if humanoid and humanoid.SeatPart then
                humanoid.Sit = false
                task.wait(0.1)
            end
            while state.loopGotoEnabled and generation == loopGotoGeneration and screenGui.Parent do
                syncHeadSitFreeze()
                character = LocalPlayer.Character
                local root = character and character:FindFirstChild("HumanoidRootPart")
                humanoid = character and character:FindFirstChildOfClass("Humanoid")
                local targetCharacter = loopGotoTarget and loopGotoTarget.Character
                local targetRoot = targetCharacter and targetCharacter:FindFirstChild("HumanoidRootPart")
                if root and targetRoot then
                    local special=state.loopGotoDirection=="Head Sit" or state.loopGotoDirection=="Snowboard"
                    if special then applyLoopGotoStability(character,root,state.loopGotoDirection=="Snowboard") else restoreLoopGotoStability() end
                    if humanoid then
                        humanoid.Sit=state.loopGotoDirection=="Head Sit"
                        humanoid.PlatformStand=state.loopGotoDirection=="Snowboard"
                    end
                    local desired=computeGotoCFrame(targetRoot,gotoOffset,state.loopGotoDirection,true)
                    root.CFrame=state.loopGotoDirection=="Head Sit" and root.CFrame:Lerp(desired,0.7) or desired
                    root.AssemblyLinearVelocity=Vector3.zero; root.AssemblyAngularVelocity=Vector3.zero
                end
                if state.loopGotoDirection=="Snowboard" then RunService.RenderStepped:Wait()
                else RunService.Heartbeat:Wait() end
            end
            humanoid=LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
            if humanoid then humanoid.Sit=false; humanoid.PlatformStand=false end
            restoreLoopGotoStability()
        end)
    else
        state.loopGotoEnabled = false
        syncHeadSitFreeze()
        loopGotoTarget = nil
        loopGotoGeneration = loopGotoGeneration + 1
        local humanoid=LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
        if humanoid then humanoid.Sit=false; humanoid.PlatformStand=false end
        restoreLoopGotoStability()
    end
end)
fireLoopGoto = loopGotoToggle
setLoopGotoToggle = loopGotoSetter

local recentLoopGotoRow=create("Frame",{Size=UDim2.new(1,0,0,22),BackgroundTransparency=1,
    LayoutOrder=nextOrder(),Parent=currentSection})
local recentLoopGotoTitle=create("TextLabel",{Size=UDim2.new(1,0,0,18),BackgroundTransparency=1,
    Text="Loop recent:",TextColor3=Color3.fromRGB(145,135,165),TextSize=9,Font=Enum.Font.Gotham,
    TextXAlignment=Enum.TextXAlignment.Left,Parent=recentLoopGotoRow})
local recentLoopGotoScroll=create("Frame",{Size=UDim2.new(1,0,0,43),Position=UDim2.new(0,0,0,19),
    BackgroundTransparency=1,BorderSizePixel=0,Parent=recentLoopGotoRow})
create("UIGridLayout",{CellSize=UDim2.new(1/3,-3,0,20),CellPadding=UDim2.new(0,4,0,2),
    FillDirectionMaxCells=3,SortOrder=Enum.SortOrder.LayoutOrder,Parent=recentLoopGotoScroll})
refreshRecentLoopGoto=function()
    for _,child in ipairs(recentLoopGotoScroll:GetChildren()) do
        if child:IsA("TextButton") then child:Destroy() end
    end
    recentLoopGotoTitle.Text=#recentLoopGotoPlayers>0 and "Loop recent:" or "Loop recent: none"
    recentLoopGotoRow.Size=#recentLoopGotoPlayers==0 and UDim2.new(1,0,0,22)
        or UDim2.new(1,0,0,#recentLoopGotoPlayers>3 and 64 or 42)
    recentLoopGotoScroll.Visible=#recentLoopGotoPlayers>0
    for index,name in ipairs(recentLoopGotoPlayers) do
        local playerName=name
        local button=create("TextButton",{Size=UDim2.new(1,0,0,20),BackgroundColor3=Color3.fromRGB(34,31,44),
            BorderSizePixel=0,Text=playerName,TextColor3=Color3.fromRGB(205,198,220),TextSize=9,
            TextTruncate=Enum.TextTruncate.AtEnd,Font=Enum.Font.Gotham,LayoutOrder=index,Parent=recentLoopGotoScroll})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=button})
        button.MouseButton1Click:Connect(function()
            if state.loopGotoEnabled then setLoopGotoToggle(false,true) end
            gotoBox.Text=playerName
            setLoopGotoToggle(true,true)
        end)
    end
end
refreshRecentLoopGoto()

do
    local lgDirRow = rowFrame(nextOrder(), 28)
    create("TextLabel", {Size=UDim2.new(0,102,0,28), BackgroundTransparency=1,
        Text="GoTo Direction", TextColor3=Color3.fromRGB(185,175,205), TextSize=10,
        Font=Enum.Font.Gotham, TextXAlignment=Enum.TextXAlignment.Left, Parent=lgDirRow})
    local lgDirBtn = create("TextButton", {
        Size=UDim2.new(1,-108,0,22), Position=UDim2.new(0,108,0,3),
        BackgroundColor3=Color3.fromRGB(50,48,65), BorderSizePixel=0,
        TextColor3=Color3.fromRGB(220,215,240), TextSize=11,
        Font=Enum.Font.GothamSemibold, Text=state.loopGotoDirection, Parent=lgDirRow})
    create("UICorner", {CornerRadius=UDim.new(0,6), Parent=lgDirBtn})
    local lgDirDropdown = create("Frame", {
        Size=UDim2.new(1,-108,0,88), Position=UDim2.new(0,108,0,30),
        BackgroundColor3=Color3.fromRGB(38,36,52),BorderSizePixel=0,Visible=false,Active=true,ZIndex=10,Parent=lgDirRow})
    create("UICorner", {CornerRadius=UDim.new(0,6), Parent=lgDirDropdown})
    create("UIGridLayout",{CellSize=UDim2.new(0.5,-3,0,20),CellPadding=UDim2.new(0,3,0,1),
        SortOrder=Enum.SortOrder.LayoutOrder,FillDirection=Enum.FillDirection.Horizontal,
        FillDirectionMaxCells=2,HorizontalAlignment=Enum.HorizontalAlignment.Center,
        VerticalAlignment=Enum.VerticalAlignment.Center,Parent=lgDirDropdown})
    local function setDirectionMenuOpen(open)
        lgDirDropdown.Visible=open==true
        lgDirRow.Size=open and UDim2.new(1,0,0,120) or UDim2.new(1,0,0,28)
    end
    local function setLoopGotoDirection(dir)
        if dir=="Up" then dir="Head Sit" end -- migrate v5.4.12 profiles
        if not table.find(loopGotoDirections,dir) then dir="Right" end
        state.loopGotoDirection = dir
        syncHeadSitFreeze()
        lgDirBtn.Text = dir
        setDirectionMenuOpen(false)
    end
    for i, dir in ipairs(loopGotoDirections) do
        local optBtn = create("TextButton", {
            Size=UDim2.new(1,0,0,20), BackgroundColor3=Color3.fromRGB(50,48,65),
            BackgroundTransparency=0.4, BorderSizePixel=0, Text=dir,
            TextColor3=Color3.fromRGB(215,210,235), TextSize=10,
            Font=Enum.Font.GothamSemibold, LayoutOrder=i, ZIndex=11, Parent=lgDirDropdown})
        optBtn.MouseButton1Click:Connect(function() setLoopGotoDirection(dir) end)
    end
    lgDirBtn.MouseButton1Click:Connect(function()
        setDirectionMenuOpen(not lgDirDropdown.Visible)
    end)
    gotoApi.setLoopDirection = setLoopGotoDirection
end
gotoApi.go=function(name) gotoApi.box.Text=tostring(name or ""); goToRequestedPlayer() end
gotoApi.returnPrevious=returnPreviousPosition
gotoApi.setLoop=function(name,on)
    if name and tostring(name)~="" then gotoApi.box.Text=tostring(name) end
    local setter=toggleRegistry["Loop Go To (uses player above)"]
    if setter then setter(on==true) end
end
state.gotoApi=gotoApi
addCleanup(function()
    state.loopGotoEnabled = false
    -- The Freeze Me cleanup runs earlier; do not turn it back on during unload.
    loopGotoFreezeSuspended=false
    loopGotoGeneration = loopGotoGeneration + 1
    loopGotoTarget = nil
    restoreLoopGotoStability()
    local humanoid=LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
    if humanoid then humanoid.Sit=false; humanoid.PlatformStand=false end
end)

-- IY-style player ESP: BoxHandleAdornment per body part plus an always-on-top
-- name and distance label. Selected mode supports any number of chosen players.
currentSection=teleportCategory
do
    local gotoDock=create("Frame",{Name="LucidGotoWindow",Size=UDim2.new(0,285,0,290),
        Position=UDim2.new(0.5,-460,0.5,-145),BackgroundColor3=Color3.fromRGB(24,22,34),
        BackgroundTransparency=0.12,BorderSizePixel=0,Active=true,Draggable=true,Visible=false,Parent=screenGui})
    create("UICorner",{CornerRadius=UDim.new(0,9),Parent=gotoDock})
    create("UIStroke",{Color=Color3.fromRGB(115,85,190),Thickness=1.3,Parent=gotoDock})
    create("TextLabel",{Size=UDim2.new(1,-112,0,34),Position=UDim2.new(0,10,0,0),BackgroundTransparency=1,
        Text="Lucid Go To",TextColor3=Color3.fromRGB(210,190,255),TextSize=14,Font=Enum.Font.GothamBold,
        TextXAlignment=Enum.TextXAlignment.Left,Parent=gotoDock})
    local gotoPin=false
    local gotoPinButton=create("TextButton",{Size=UDim2.new(0,32,0,26),Position=UDim2.new(1,-104,0,4),
        BackgroundColor3=Color3.fromRGB(65,58,85),BorderSizePixel=0,Text="Pin",TextColor3=Color3.fromRGB(225,215,235),
        TextSize=9,Font=Enum.Font.GothamSemibold,Parent=gotoDock})
    local gotoAttachButton=create("TextButton",{Size=UDim2.new(0,28,0,26),Position=UDim2.new(1,-32,0,4),
        BackgroundColor3=Color3.fromRGB(105,65,75),BorderSizePixel=0,Text="X",TextColor3=Color3.new(1,1,1),
        TextSize=11,Font=Enum.Font.GothamBold,Parent=gotoDock})
    create("UICorner",{CornerRadius=UDim.new(0,6),Parent=gotoPinButton}); create("UICorner",{CornerRadius=UDim.new(0,6),Parent=gotoAttachButton})
    local gotoCollapseButton=create("TextButton",{Size=UDim2.new(0,28,0,26),Position=UDim2.new(1,-68,0,4),
        BackgroundColor3=Color3.fromRGB(65,58,85),BorderSizePixel=0,Text="-",TextColor3=Color3.new(1,1,1),
        TextSize=14,Font=Enum.Font.GothamBold,Parent=gotoDock})
    create("UICorner",{CornerRadius=UDim.new(0,6),Parent=gotoCollapseButton})
    local gotoDockContent=create("ScrollingFrame",{Size=UDim2.new(1,-16,1,-60),Position=UDim2.new(0,8,0,38),
        BackgroundTransparency=1,BorderSizePixel=0,ScrollBarThickness=3,AutomaticCanvasSize=Enum.AutomaticSize.Y,
        ScrollingDirection=Enum.ScrollingDirection.Y,VerticalScrollBarInset=Enum.ScrollBarInset.Always,
        CanvasSize=UDim2.new(),Parent=gotoDock})
    local gotoResize=makeResizableWindow(gotoDock,235,140)
    local gotoDetached=false
    local function setGotoDetached(value)
        gotoDetached=value
        gotoTools.Parent=value and gotoDockContent or gotoAttachedHost
        gotoDock.Visible=value
        detachGotoButton.Text=value and "Go To Detached" or "Detach Go To Window"
    end
    detachGotoButton.MouseButton1Click:Connect(function() setGotoDetached(not gotoDetached) end)
    gotoAttachButton.MouseButton1Click:Connect(function() setGotoDetached(false) end)
    local function setGotoPinned(value)
        gotoPin=value==true; gotoPinButton.Text=gotoPin and "ON" or "Pin"
        gotoPinButton.BackgroundColor3=gotoPin and Color3.fromRGB(150,115,45) or Color3.fromRGB(65,58,85)
    end
    gotoPinButton.MouseButton1Click:Connect(function() setGotoPinned(not gotoPin) end)
    local gotoDockExpanded=true
    local gotoLayout
    local function setGotoMinimized(value)
        if gotoDockExpanded==not value then return end
        if value then gotoLayout.expandedHeight=gotoDock.Size.Y.Offset end
        gotoDockExpanded=not value
        gotoDockContent.Visible=gotoDockExpanded
        gotoResize.Visible=gotoDockExpanded
        gotoDock.Size=UDim2.fromOffset(gotoDock.Size.X.Offset,value and 34 or gotoLayout.expandedHeight)
        gotoCollapseButton.Text=value and "+" or "-"
    end
    gotoCollapseButton.MouseButton1Click:Connect(function() setGotoMinimized(gotoDockExpanded) end)
    gotoLayout=registerDetachableWindow(gotoDock,function() return gotoPin end,function() return gotoDetached end,setGotoPinned,setGotoDetached,
        function() return not gotoDockExpanded end,setGotoMinimized)
    addCleanup(function() setGotoDetached(false) end)
end

local function initializePlayerESP()
    useCategory("Player ESP")

    local function highlightColor(hex,fallback)
        local clean=tostring(hex or ""):gsub("#","")
        local value=#clean==6 and tonumber(clean,16) or nil
        if not value then return fallback end
        return Color3.fromRGB(math.floor(value/65536)%256,math.floor(value/256)%256,value%256)
    end

    local mode = "off"
    local holders = {}
    local selectedPlayers = {}
    local espTransparency = state.espTransparency
    local espMaxDistance=state.espMaxDistance
    local espShowDetails=true
    local espHideDead=true
    local espUseHighlight=false
    local yellowNames={}
    local running = true
    local setAll
    local setTarget
    local setEnemy
    local setHighlight
    local switchingEspMode=false
    local restoreHighlightAfterAll=false

    local selectRow = rowFrame(nextOrder(), 30)
    local selectBox = styledBox(selectRow, {
        Size=UDim2.new(1,-72,0,26), Position=UDim2.new(0,0,0.5,-13),
        Text="", PlaceholderText="Player name to ESP...",
    })
    local addSelectedButton = create("TextButton", {
        Size=UDim2.new(0,30,0,26), Position=UDim2.new(1,-64,0.5,-13),
        BackgroundColor3=Color3.fromRGB(70,120,80), BorderSizePixel=0, Text="+",
        TextColor3=Color3.fromRGB(245,255,245), TextSize=18, Font=Enum.Font.GothamBold,
        Parent=selectRow,
    })
    create("UICorner", { CornerRadius=UDim.new(0,6), Parent=addSelectedButton })
    local removeSelectedButton=create("TextButton",{Size=UDim2.new(0,30,0,26),Position=UDim2.new(1,-30,0.5,-13),
        BackgroundColor3=Color3.fromRGB(120,65,70),BorderSizePixel=0,Text="-",TextColor3=Color3.new(1,1,1),
        TextSize=18,Font=Enum.Font.GothamBold,Parent=selectRow})
    create("UICorner",{CornerRadius=UDim.new(0,6),Parent=removeSelectedButton})
    local selectedStatus = create("TextLabel", {
        Size=UDim2.new(1,-58,0,24), BackgroundTransparency=1, Text="Selected: none",
        TextColor3=Color3.fromRGB(175,165,195), TextSize=10, Font=Enum.Font.Gotham,
        TextXAlignment=Enum.TextXAlignment.Left, TextTruncate=Enum.TextTruncate.AtEnd,
        LayoutOrder=nextOrder(), Parent=currentSection,
    })
    local clearSelectedButton = create("TextButton", {
        Size=UDim2.new(0,52,0,22), Position=UDim2.new(1,-52,0,0),
        BackgroundColor3=Color3.fromRGB(75,48,62), BorderSizePixel=0, Text="Clear",
        TextColor3=Color3.fromRGB(235,215,225), TextSize=10, Font=Enum.Font.GothamSemibold,
        Parent=selectedStatus,
    })
    create("UICorner", { CornerRadius=UDim.new(0,5), Parent=clearSelectedButton })

    local transparencyRow = rowFrame(nextOrder(), 28)
    create("TextLabel", {
        Size=UDim2.new(1,-78,1,0), BackgroundTransparency=1,
        Text="ESP transparency (0-1)", TextColor3=Color3.fromRGB(185,175,205),
        TextSize=11, Font=Enum.Font.Gotham, TextXAlignment=Enum.TextXAlignment.Left,
        Parent=transparencyRow,
    })
    local transparencyBox = styledBox(transparencyRow, {
        Size=UDim2.new(0,70,0,24), Position=UDim2.new(1,-70,0.5,-12), Text="0.78",
        PlaceholderText="0-1",
    })
    transparencyBox.FocusLost:Connect(function()
        espTransparency=math.clamp(tonumber(transparencyBox.Text) or espTransparency,0.05,1)
        state.espTransparency=espTransparency
        transparencyBox.Text=string.format("%.2f",espTransparency)
        for _, data in pairs(holders) do
            if data.folder then
                for _, item in ipairs(data.folder:GetChildren()) do
                    if item:IsA("BoxHandleAdornment") then item.Transparency=espTransparency end
                end
            end
        end
    end)
    local distanceRow=rowFrame(nextOrder(),28)
    create("TextLabel",{Size=UDim2.new(1,-78,1,0),BackgroundTransparency=1,Text="Maximum distance",
        TextColor3=Color3.fromRGB(185,175,205),TextSize=11,Font=Enum.Font.Gotham,
        TextXAlignment=Enum.TextXAlignment.Left,Parent=distanceRow})
    local distanceBox=styledBox(distanceRow,{Size=UDim2.new(0,70,0,24),Position=UDim2.new(1,-70,0.5,-12),Text="5000"})
    distanceBox.FocusLost:Connect(function()
        espMaxDistance=math.clamp(tonumber(distanceBox.Text) or espMaxDistance,25,100000)
        state.espMaxDistance=espMaxDistance
        distanceBox.Text=tostring(espMaxDistance)
    end)

    local function updateSelectedStatus()
        local names = {}
        for player in pairs(selectedPlayers) do table.insert(names, player.Name) end
        table.sort(names)
        selectedStatus.Text = #names > 0 and ("Selected: "..table.concat(names, ", ")) or "Selected: none"
    end

    local function removeESP(player)
        local data = holders[player]
        if data and data.folder then data.folder:Destroy() end
        holders[player] = nil
    end

    local function clearESP()
        for player in pairs(holders) do removeESP(player) end
    end

    local function addESP(player)
        if player == LocalPlayer then return end
        local character = player.Character
        local head = character and character:FindFirstChild("Head")
        local root = character and character:FindFirstChild("HumanoidRootPart")
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        if not character or not head or not root or not humanoid then return end

        removeESP(player)
        local folder = Instance.new("Folder")
        folder.Name = player.Name.."_LucidESP"
        folder.Parent = screenGui

        local priorityYellow=yellowNames[player.Name]==true
        local priorityPink=not priorityYellow and state.pinkHighlightNames[player.Name]==true
        local priorityBlack=not priorityYellow and not priorityPink and state.blackHighlightNames[player.Name]==true
        local priorityOrange=not priorityYellow and not priorityPink and not priorityBlack and state.orangeHighlightNames[player.Name]==true
        local priorityColor=priorityYellow and highlightColor(state.specialHighlightColor,Color3.fromRGB(255,225,45))
            or (priorityPink and highlightColor(state.superSpecialHighlightColor,Color3.fromRGB(255,155,205))
            or (priorityBlack and highlightColor(state.highPriorityHighlightColor,Color3.fromRGB(205,35,75))
            or (priorityOrange and highlightColor(state.exploiterHighlightColor,Color3.fromRGB(255,122,53)) or player.TeamColor.Color)))
        if espUseHighlight then
            local highlight=Instance.new("Highlight"); highlight.Name=player.Name
            highlight.Adornee=character; highlight.DepthMode=Enum.HighlightDepthMode.AlwaysOnTop
            highlight.FillColor=priorityColor
            highlight.OutlineColor=(priorityYellow or priorityPink or priorityBlack)
                and priorityColor:Lerp(Color3.new(1,1,1),0.35) or Color3.new(1,1,1)
            highlight.FillTransparency=state.espHighlightStyle=="Hard" and 1
                or (priorityPink and math.clamp(espTransparency-0.08,0,0.88) or math.clamp(espTransparency+0.08,0,0.94))
            highlight.OutlineTransparency=state.espHighlightStyle=="Hard" and math.clamp(espTransparency-0.7,0,0.3) or 0.58
            highlight.Parent=folder
        end
        for _, part in ipairs(character:GetChildren()) do
            -- HumanoidRootPart is invisible and overlaps the torso, which made
            -- IY-style boxes appear nearly solid on compact R15 avatars.
            if not espUseHighlight and part:IsA("BasePart") and part.Name ~= "HumanoidRootPart" and part.Transparency < 1 then
                local adornment = Instance.new("BoxHandleAdornment")
                adornment.Name = player.Name
                adornment.Adornee = part
                adornment.AlwaysOnTop = true
                adornment.ZIndex = 10
                adornment.Size = part.Size
                adornment.Transparency = espTransparency
                if priorityYellow or priorityPink or priorityBlack then adornment.Color3=priorityColor else adornment.Color=player.TeamColor end
                adornment.Parent = folder
            end
        end

        local billboard = Instance.new("BillboardGui")
        billboard.Name = player.Name
        billboard.Adornee = head
        billboard.Size = UDim2.new(0,180,0,60)
        billboard.StudsOffset = Vector3.new(0,2.5,0)
        billboard.AlwaysOnTop = true
        billboard.Parent = folder
        local label = Instance.new("TextLabel")
        label.Size = UDim2.new(1,0,1,0)
        label.BackgroundTransparency = 1
        label.Font = Enum.Font.SourceSansSemibold
        label.TextSize = 17
        label.TextColor3 = Color3.new(1,1,1)
        label.TextStrokeTransparency = 0
        label.TextYAlignment = Enum.TextYAlignment.Bottom
        label.Parent = billboard
        holders[player] = { folder=folder, character=character, root=root, label=label }
    end

    local function wantedPlayers()
        local wanted = {}
        local localRoot=LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
        local function eligible(player)
            local char=player.Character; local root=char and char:FindFirstChild("HumanoidRootPart")
            local hum=char and char:FindFirstChildOfClass("Humanoid")
            if not root or (espHideDead and (not hum or hum.Health<=0)) then return false end
            return not localRoot or (localRoot.Position-root.Position).Magnitude<=espMaxDistance
        end
        if mode == "all" then
            for _, player in ipairs(Players:GetPlayers()) do
                if player ~= LocalPlayer and eligible(player) then wanted[player] = true end
            end
        elseif mode == "enemy" then
            for _, player in ipairs(Players:GetPlayers()) do
                if player ~= LocalPlayer and player.Team ~= LocalPlayer.Team and eligible(player) then
                    wanted[player] = true
                end
            end
        elseif mode == "target" then
            for player in pairs(selectedPlayers) do
                if player.Parent == Players and eligible(player) then wanted[player] = true end
            end
        end
        return wanted
    end

    local function refreshESP()
        local wanted = wantedPlayers()
        for player in pairs(holders) do
            if not wanted[player] then removeESP(player) end
        end
        for player in pairs(wanted) do
            local data = holders[player]
            if not data or data.character ~= player.Character or not data.folder.Parent then
                addESP(player)
            end
        end
    end

    local function addSelectedPlayer()
        local target = findGotoPlayer(selectBox.Text)
        if not target then
            selectBox.Text="Player not found"
            task.delay(1,function() if selectBox.Parent and selectBox.Text=="Player not found" then selectBox.Text="" end end)
            return
        end
        selectedPlayers[target]=true
        selectBox.Text=""
        updateSelectedStatus()
        if mode=="target" then refreshESP() end
    end
    addSelectedButton.MouseButton1Click:Connect(addSelectedPlayer)
    removeSelectedButton.MouseButton1Click:Connect(function()
        local target=findGotoPlayer(selectBox.Text)
        if target then selectedPlayers[target]=nil; selectBox.Text=""; updateSelectedStatus(); refreshESP() end
    end)
    selectBox.FocusLost:Connect(function(enterPressed) if enterPressed then addSelectedPlayer() end end)
    clearSelectedButton.MouseButton1Click:Connect(function()
        table.clear(selectedPlayers)
        updateSelectedStatus()
        if mode=="target" then refreshESP() end
    end)

    local _, _, allSetter = createToggle("ESP All", nextOrder(), false, function(on)
        if on then
            if setTarget then setTarget(false) end
            if setEnemy then setEnemy(false) end
            mode = "all"
            state.namedHighlightsSuppressed=false
            if restoreHighlightAfterAll and setHighlight then
                setHighlight(true); restoreHighlightAfterAll=false
            end
            if state.yellowHighlightApi.refresh then state.yellowHighlightApi.refresh() end
            if state.pinkHighlightApi.refresh then state.pinkHighlightApi.refresh() end
            if state.blackHighlightApi.refresh then state.blackHighlightApi.refresh() end
            if state.orangeHighlightApi.refresh then state.orangeHighlightApi.refresh() end
        elseif mode == "all" then
            mode = "off"
            if not switchingEspMode then
                restoreHighlightAfterAll=espUseHighlight
                if setHighlight then setHighlight(false) end
                state.namedHighlightsSuppressed=true
                if state.yellowHighlightApi.refresh then state.yellowHighlightApi.refresh() end
                if state.pinkHighlightApi.refresh then state.pinkHighlightApi.refresh() end
                if state.blackHighlightApi.refresh then state.blackHighlightApi.refresh() end
                if state.orangeHighlightApi.refresh then state.orangeHighlightApi.refresh() end
            end
        end
        refreshESP()
    end)
    setAll = allSetter

    local _, _, targetSetter = createToggle("ESP Selected", nextOrder(), false, function(on)
        if on then
            if next(selectedPlayers) == nil then
                selectBox.Text = "Add a player first"
                task.delay(1.2, function() if selectBox.Parent and selectBox.Text=="Add a player first" then selectBox.Text="" end end)
                task.defer(function() if setTarget then setTarget(false) end end)
                return
            end
            if setAll then switchingEspMode=true; setAll(false); switchingEspMode=false end
            if setEnemy then setEnemy(false) end
            mode = "target"
        elseif mode == "target" then
            mode = "off"
        end
        refreshESP()
    end)
    setTarget = targetSetter

    local _, _, enemySetter = createToggle("ESP Enemy Team", nextOrder(), false, function(on)
        if on then
            if setAll then switchingEspMode=true; setAll(false); switchingEspMode=false end
            if setTarget then setTarget(false) end
            mode = "enemy"
        elseif mode == "enemy" then
            mode = "off"
        end
        refreshESP()
    end)
    setEnemy = enemySetter
    createToggle("ESP Show Health/Distance",nextOrder(),true,function(on) espShowDetails=on end)
    createToggle("ESP Hide Dead",nextOrder(),true,function(on) espHideDead=on; refreshESP() end)
    local _,_,highlightSetter=createToggle("ESP Highlight Mode",nextOrder(),false,function(on)
        espUseHighlight=on; clearESP(); refreshESP()
    end)
    setHighlight=highlightSetter
    local highlightStyleButton=create("TextButton",{Size=UDim2.new(1,0,0,28),BackgroundColor3=Color3.fromRGB(54,46,76),
        BorderSizePixel=0,Text="Highlight Style: Hard",TextColor3=Color3.fromRGB(225,215,240),TextSize=11,
        Font=Enum.Font.GothamSemibold,LayoutOrder=nextOrder(),Parent=currentSection})
    create("UICorner",{CornerRadius=UDim.new(0,6),Parent=highlightStyleButton})
    highlightStyleButton.MouseButton1Click:Connect(function()
        state.espHighlightStyle=state.espHighlightStyle=="Hard" and "Soft" or "Hard"
        highlightStyleButton.Text="Highlight Style: "..state.espHighlightStyle
        clearESP(); refreshESP()
        if state.yellowHighlightApi.refresh then state.yellowHighlightApi.refresh() end
        if state.pinkHighlightApi.refresh then state.pinkHighlightApi.refresh() end
        if state.blackHighlightApi.refresh then state.blackHighlightApi.refresh() end
        if state.orangeHighlightApi.refresh then state.orangeHighlightApi.refresh() end
    end)

    sectionLabel("Special Player Highlights",nextOrder())
    local function renderHighlightRoster(container,online,offline,color,onRemove,visible)
        for _,child in ipairs(container:GetChildren()) do if child:IsA("GuiObject") then child:Destroy() end end
        -- Collapsed rosters retain only their saved-name tables and count. This
        -- avoids hundreds of invisible GUI/layout instances for large lists.
        if not visible then return end
        local order=0
        local function addGroup(title,names)
            if #names==0 then return end
            order=order+1
            create("TextLabel",{Size=UDim2.new(1,0,0,20),BackgroundTransparency=1,Text=title,
                TextColor3=color,TextSize=10,Font=Enum.Font.GothamSemibold,
                TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=order,Parent=container})
            for _,name in ipairs(names) do
                order=order+1
                local row=create("Frame",{Size=UDim2.new(1,0,0,24),BackgroundColor3=Color3.fromRGB(30,28,38),
                    BackgroundTransparency=0.2,BorderSizePixel=0,LayoutOrder=order,Parent=container})
                create("UICorner",{CornerRadius=UDim.new(0,5),Parent=row})
                create("TextLabel",{Size=UDim2.new(1,-36,1,0),Position=UDim2.new(0,8,0,0),BackgroundTransparency=1,
                    Text="• "..name,TextColor3=color,TextSize=10,Font=Enum.Font.Gotham,
                    TextXAlignment=Enum.TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd,Parent=row})
                local remove=create("TextButton",{Size=UDim2.new(0,26,0,20),Position=UDim2.new(1,-28,0.5,-10),
                    BackgroundColor3=Color3.fromRGB(92,42,52),BorderSizePixel=0,Text="-",
                    TextColor3=Color3.fromRGB(245,225,230),TextSize=15,Font=Enum.Font.GothamBold,Parent=row})
                create("UICorner",{CornerRadius=UDim.new(0,5),Parent=remove})
                remove.MouseButton1Click:Connect(function() onRemove(name) end)
            end
        end
        addGroup("Online",online); addGroup("Saved offline",offline)
        if order==0 then
            create("TextLabel",{Size=UDim2.new(1,0,0,22),BackgroundTransparency=1,Text="No highlighted players",
                TextColor3=color,TextSize=10,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,
                LayoutOrder=1,Parent=container})
        end
    end
    local function registerHighlightListWindow(api,list,title,key,restoreVisible,refreshList)
        local originalParent=list.Parent
        local detached=false
        local pinned=true
        local minimized=false
        local window=create("Frame",{Name="Lucid"..key.."ListWindow",Size=UDim2.new(0,330,0,300),
            Position=UDim2.new(0.5,-165,0.5,-150),BackgroundColor3=Color3.fromRGB(24,22,34),
            BackgroundTransparency=0.12,BorderSizePixel=0,Active=true,Draggable=true,Visible=false,Parent=screenGui})
        create("UICorner",{CornerRadius=UDim.new(0,9),Parent=window})
        create("UIStroke",{Color=Color3.fromRGB(115,85,190),Thickness=1.3,Parent=window})
        create("TextLabel",{Size=UDim2.new(1,-116,0,34),Position=UDim2.new(0,10,0,0),BackgroundTransparency=1,
            Text=title,TextColor3=Color3.fromRGB(210,190,255),TextSize=12,Font=Enum.Font.GothamBold,
            TextXAlignment=Enum.TextXAlignment.Left,Parent=window})
        local function control(text,x,width,color)
            local button=create("TextButton",{Size=UDim2.new(0,width,0,26),Position=UDim2.new(1,x,0,4),
                BackgroundColor3=color,BorderSizePixel=0,Text=text,TextColor3=Color3.new(1,1,1),
                TextSize=11,Font=Enum.Font.GothamSemibold,Parent=window})
            create("UICorner",{CornerRadius=UDim.new(0,6),Parent=button})
            return button
        end
        local pin=control("ON",-106,34,Color3.fromRGB(150,115,45))
        local minimize=control("-",-68,28,Color3.fromRGB(65,58,85))
        local close=control("X",-32,28,Color3.fromRGB(105,65,75))
        local body=create("ScrollingFrame",{Size=UDim2.new(1,-16,1,-44),Position=UDim2.new(0,8,0,38),
            BackgroundTransparency=1,BorderSizePixel=0,ScrollBarThickness=3,AutomaticCanvasSize=Enum.AutomaticSize.Y,
            CanvasSize=UDim2.new(),Parent=window})
        local layout
        local function setMinimized(value)
            if minimized==value then return end
            if value then layout.expandedHeight=window.Size.Y.Offset end
            minimized=value
            body.Visible=not value
            window.Size=UDim2.fromOffset(window.Size.X.Offset,value and 34 or layout.expandedHeight)
            minimize.Text=value and "+" or "-"
        end
        local function setPinned(value)
            pinned=value==true
            pin.Text=pinned and "ON" or "Pin"
            pin.BackgroundColor3=pinned and Color3.fromRGB(150,115,45) or Color3.fromRGB(65,58,85)
        end
        local function setDetached(value)
            detached=value==true; api.listDetached=detached
            list.Parent=detached and body or originalParent
            list.Visible=detached or restoreVisible()
            window.Visible=detached and not state.photoModeEnabled
            refreshList()
        end
        api.openList=function()
            setMinimized(false)
            setDetached(true)
        end
        pin.MouseButton1Click:Connect(function() setPinned(not pinned) end)
        minimize.MouseButton1Click:Connect(function() setMinimized(not minimized) end)
        close.MouseButton1Click:Connect(function() setDetached(false) end)
        layout=registerDetachableWindow(window,function() return pinned end,function() return detached end,setPinned,setDetached,
            function() return minimized end,setMinimized)
        addCleanup(function() if window.Parent then setDetached(false) end end)
    end
    local yellowHighlights={}
    local yellowCharacterConnections={}
    local specialColorRow=rowFrame(nextOrder(),28)
    local specialColorBox=styledBox(specialColorRow,{Size=UDim2.new(1,0,0,26),Text=state.specialHighlightColor,PlaceholderText="Special color — #RRGGBB"})
    local yellowRow=rowFrame(nextOrder(),30)
    local yellowBox=styledBox(yellowRow,{Size=UDim2.new(1,-72,0,26),Text="",PlaceholderText="Special username/display name"})
    local yellowAdd=create("TextButton",{Size=UDim2.new(0,30,0,26),Position=UDim2.new(1,-64,0,0),
        BackgroundColor3=Color3.fromRGB(125,105,38),BorderSizePixel=0,Text="+",TextColor3=Color3.new(1,1,1),
        TextSize=18,Font=Enum.Font.GothamBold,Parent=yellowRow})
    local yellowRemove=create("TextButton",{Size=UDim2.new(0,30,0,26),Position=UDim2.new(1,-30,0,0),
        BackgroundColor3=Color3.fromRGB(95,55,60),BorderSizePixel=0,Text="-",TextColor3=Color3.new(1,1,1),
        TextSize=18,Font=Enum.Font.GothamBold,Parent=yellowRow})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=yellowAdd}); create("UICorner",{CornerRadius=UDim.new(0,5),Parent=yellowRemove})
    local yellowStatus=create("TextButton",{Size=UDim2.new(1,0,0,24),BackgroundColor3=Color3.fromRGB(38,34,50),
        BorderSizePixel=0,Text=">  Highlighted Players (0)",
        TextColor3=Color3.fromRGB(220,205,120),TextSize=10,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,
        LayoutOrder=nextOrder(),Parent=currentSection})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=yellowStatus})
    create("UIPadding",{PaddingLeft=UDim.new(0,8),Parent=yellowStatus})
    local yellowList=create("Frame",{Size=UDim2.new(1,0,0,0),AutomaticSize=Enum.AutomaticSize.Y,
        BackgroundTransparency=1,Visible=false,LayoutOrder=nextOrder(),Parent=currentSection})
    create("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,3),Parent=yellowList})
    local yellowListOpen=false
    local removeYellowHighlight

    local function refreshYellowStatus()
        local online,offline={},{}
        for name in pairs(yellowNames) do table.insert(Players:FindFirstChild(name) and online or offline,name) end
        table.sort(online,function(a,b) return a:lower()<b:lower() end)
        table.sort(offline,function(a,b) return a:lower()<b:lower() end)
        renderHighlightRoster(yellowList,online,offline,Color3.fromRGB(220,205,120),function(name)
            yellowNames[name]=nil
            for playerKey in pairs(yellowHighlights) do if playerKey.Name==name then removeYellowHighlight(playerKey) end end
            refreshYellowStatus(); refreshESP()
            if state.pinkHighlightApi.refresh then state.pinkHighlightApi.refresh() end
            if state.blackHighlightApi.refresh then state.blackHighlightApi.refresh() end
        end,yellowListOpen or state.yellowHighlightApi.listDetached)
        yellowStatus.Text=(yellowListOpen and "v  " or ">  ").."Highlighted Players ("..(#online+#offline)..")"
    end
    yellowStatus.MouseButton1Click:Connect(function()
        if state.yellowHighlightApi.listDetached then state.yellowHighlightApi.openList(); return end
        yellowListOpen=not yellowListOpen; yellowList.Visible=yellowListOpen; refreshYellowStatus()
    end)
    removeYellowHighlight=function(player)
        local highlight=yellowHighlights[player]
        if highlight and highlight.Parent then highlight:Destroy() end
        yellowHighlights[player]=nil
    end
    local function applyYellowHighlight(player)
        local character=player and player.Character
        if state.namedHighlightsSuppressed or not player or not yellowNames[player.Name] or not character then
            if player then removeYellowHighlight(player) end
            return
        end
        local highlight=yellowHighlights[player]
        if not highlight or not highlight.Parent or highlight.Adornee~=character then
            removeYellowHighlight(player)
            highlight=Instance.new("Highlight")
            highlight.Name="LucidYellowPlayerHighlight"; highlight.Adornee=character
            highlight.DepthMode=Enum.HighlightDepthMode.AlwaysOnTop; highlight.Parent=screenGui
            yellowHighlights[player]=highlight
        end
        local color=highlightColor(state.specialHighlightColor,Color3.fromRGB(255,225,45))
        local fillTransparency=state.espHighlightStyle=="Hard" and 1 or math.clamp(espTransparency+0.08,0,0.94)
        local outlineColor=color:Lerp(Color3.new(1,1,1),0.35)
        local outlineTransparency=state.espHighlightStyle=="Hard" and math.clamp(espTransparency-0.7,0,0.3) or 0.58
        if highlight.FillColor~=color then highlight.FillColor=color end
        if highlight.FillTransparency~=fillTransparency then highlight.FillTransparency=fillTransparency end
        if highlight.OutlineColor~=outlineColor then highlight.OutlineColor=outlineColor end
        if highlight.OutlineTransparency~=outlineTransparency then highlight.OutlineTransparency=outlineTransparency end
    end
    local function watchYellowPlayer(player)
        if player==LocalPlayer or yellowCharacterConnections[player] then return end
        yellowCharacterConnections[player]=track(player.CharacterAdded:Connect(function()
            task.defer(function() applyYellowHighlight(player) end)
        end))
        applyYellowHighlight(player)
    end
    local function addYellowPlayer()
        local player=findGotoPlayer(yellowBox.Text)
        if not player then yellowBox.Text="Player not found"; return end
        if state.assignExclusiveHighlight then state.assignExclusiveHighlight(player.Name,"Special")
        else yellowNames[player.Name]=true; watchYellowPlayer(player); applyYellowHighlight(player); refreshYellowStatus(); refreshESP() end
        yellowBox.Text=""
    end
    local function removeYellowPlayer()
        local query=yellowBox.Text:match("^%s*(.-)%s*$"):lower(); local removedName=nil
        if query=="" then yellowBox.Text="Enter a player name"; return end
        local player=findGotoPlayer(query)
        if player and yellowNames[player.Name] then removedName=player.Name end
        if not removedName then
            for name in pairs(yellowNames) do if name:lower():sub(1,#query)==query then removedName=name; break end end
        end
        if removedName then
            yellowNames[removedName]=nil
            for playerKey in pairs(yellowHighlights) do if playerKey.Name==removedName then removeYellowHighlight(playerKey) end end
        end
        yellowBox.Text=""; refreshYellowStatus(); refreshESP()
        if state.pinkHighlightApi.refresh then state.pinkHighlightApi.refresh() end
        if state.blackHighlightApi.refresh then state.blackHighlightApi.refresh() end
    end
    yellowAdd.MouseButton1Click:Connect(addYellowPlayer); yellowRemove.MouseButton1Click:Connect(removeYellowPlayer)
    yellowBox.FocusLost:Connect(function(enterPressed) if enterPressed then addYellowPlayer() end end)
    track(Players.PlayerAdded:Connect(function(player) watchYellowPlayer(player); refreshYellowStatus() end))
    track(Players.PlayerRemoving:Connect(function(player)
        removeYellowHighlight(player); task.defer(refreshYellowStatus)
    end))
    for _,player in ipairs(Players:GetPlayers()) do watchYellowPlayer(player) end
    state.yellowHighlightApi.getNames=function()
        local names={}; for name in pairs(yellowNames) do table.insert(names,name) end; return names
    end
    state.yellowHighlightApi.setNames=function(names)
        table.clear(yellowNames)
        if type(names)=="table" then for _,name in ipairs(names) do if type(name)=="string" then yellowNames[name]=true end end end
        for player in pairs(yellowHighlights) do removeYellowHighlight(player) end
        for _,player in ipairs(Players:GetPlayers()) do watchYellowPlayer(player); applyYellowHighlight(player) end
        refreshYellowStatus(); refreshESP()
        if state.pinkHighlightApi.refresh then state.pinkHighlightApi.refresh() end
        if state.blackHighlightApi.refresh then state.blackHighlightApi.refresh() end
    end
    state.yellowHighlightApi.refresh=function()
        for _,player in ipairs(Players:GetPlayers()) do applyYellowHighlight(player) end
    end
    state.yellowHighlightApi.setColor=function(value)
        local clean=tostring(value or ""):gsub("#",""):upper()
        if #clean~=6 or not tonumber(clean,16) then return false end
        state.specialHighlightColor="#"..clean; specialColorBox.Text=state.specialHighlightColor
        clearESP(); refreshESP(); state.yellowHighlightApi.refresh(); return true
    end
    specialColorBox.FocusLost:Connect(function()
        if not state.yellowHighlightApi.setColor(specialColorBox.Text) then specialColorBox.Text=state.specialHighlightColor end
    end)
    state.yellowHighlightApi.refreshColor=function() specialColorBox.Text=state.specialHighlightColor end
    registerHighlightListWindow(state.yellowHighlightApi,yellowList,"Special Highlights","SH",function() return yellowListOpen end,refreshYellowStatus)
    local clearYellowButton=create("TextButton",{Size=UDim2.new(1,0,0,28),BackgroundColor3=Color3.fromRGB(105,82,34),
        BorderSizePixel=0,Text="Clear Special Highlights",TextColor3=Color3.fromRGB(240,235,245),TextSize=11,
        Font=Enum.Font.GothamSemibold,LayoutOrder=nextOrder(),Parent=currentSection})
    create("UICorner",{CornerRadius=UDim.new(0,6),Parent=clearYellowButton})
    clearYellowButton.MouseButton1Click:Connect(function()
        state.yellowHighlightApi.setNames({}); clearYellowButton.Text="Yellow highlights cleared"
        task.delay(1,function() if clearYellowButton.Parent then clearYellowButton.Text="Clear Special Highlights" end end)
    end)

    sectionLabel("Super Special Player Highlights",nextOrder())
    do
        local pinkHighlights={}
        local pinkConnections={}
        local superColorRow=rowFrame(nextOrder(),28)
        local superColorBox=styledBox(superColorRow,{Size=UDim2.new(1,0,0,26),Text=state.superSpecialHighlightColor,PlaceholderText="Super Special color — #RRGGBB"})
        local pinkRow=rowFrame(nextOrder(),30)
        local pinkBox=styledBox(pinkRow,{Size=UDim2.new(1,-72,0,26),Text="",PlaceholderText="Super Special username/display name"})
        local pinkAdd=create("TextButton",{Size=UDim2.new(0,30,0,26),Position=UDim2.new(1,-64,0,0),
            BackgroundColor3=Color3.fromRGB(184,103,143),BorderSizePixel=0,Text="+",TextColor3=Color3.new(1,1,1),
            TextSize=18,Font=Enum.Font.GothamBold,Parent=pinkRow})
        local pinkRemove=create("TextButton",{Size=UDim2.new(0,30,0,26),Position=UDim2.new(1,-30,0,0),
            BackgroundColor3=Color3.fromRGB(95,55,70),BorderSizePixel=0,Text="-",TextColor3=Color3.new(1,1,1),
            TextSize=18,Font=Enum.Font.GothamBold,Parent=pinkRow})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=pinkAdd}); create("UICorner",{CornerRadius=UDim.new(0,5),Parent=pinkRemove})
        local pinkStatus=create("TextButton",{Size=UDim2.new(1,0,0,24),BackgroundColor3=Color3.fromRGB(38,34,50),
            BorderSizePixel=0,Text=">  Highlighted Players (0)",
            TextColor3=Color3.fromRGB(255,190,220),TextSize=10,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,
            LayoutOrder=nextOrder(),Parent=currentSection})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=pinkStatus})
        create("UIPadding",{PaddingLeft=UDim.new(0,8),Parent=pinkStatus})
        local pinkList=create("Frame",{Size=UDim2.new(1,0,0,0),AutomaticSize=Enum.AutomaticSize.Y,
            BackgroundTransparency=1,Visible=false,LayoutOrder=nextOrder(),Parent=currentSection})
        create("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,3),Parent=pinkList})
        local pinkListOpen=false
        local removePinkHighlight
        local function refreshPinkStatus()
            local online,offline={},{}
            for name in pairs(state.pinkHighlightNames) do table.insert(Players:FindFirstChild(name) and online or offline,name) end
            table.sort(online,function(a,b) return a:lower()<b:lower() end)
            table.sort(offline,function(a,b) return a:lower()<b:lower() end)
            renderHighlightRoster(pinkList,online,offline,Color3.fromRGB(255,190,220),function(name)
                state.pinkHighlightNames[name]=nil
                for playerKey in pairs(pinkHighlights) do if playerKey.Name==name then removePinkHighlight(playerKey) end end
                refreshPinkStatus(); refreshESP()
                if state.blackHighlightApi.refresh then state.blackHighlightApi.refresh() end
            end,pinkListOpen or state.pinkHighlightApi.listDetached)
            pinkStatus.Text=(pinkListOpen and "v  " or ">  ").."Highlighted Players ("..(#online+#offline)..")"
        end
        pinkStatus.MouseButton1Click:Connect(function()
            if state.pinkHighlightApi.listDetached then state.pinkHighlightApi.openList(); return end
            pinkListOpen=not pinkListOpen; pinkList.Visible=pinkListOpen; refreshPinkStatus()
        end)
        removePinkHighlight=function(player)
            local highlight=pinkHighlights[player]
            if highlight and highlight.Parent then highlight:Destroy() end
            pinkHighlights[player]=nil
        end
        local function applyPinkHighlight(player)
            local character=player and player.Character
            if state.namedHighlightsSuppressed or not player or not state.pinkHighlightNames[player.Name] or yellowNames[player.Name] or not character then
                if player then removePinkHighlight(player) end
                return
            end
            local highlight=pinkHighlights[player]
            if not highlight or not highlight.Parent or highlight.Adornee~=character then
                removePinkHighlight(player)
                highlight=Instance.new("Highlight")
                highlight.Name="LucidPinkPlayerHighlight"; highlight.Adornee=character
                highlight.DepthMode=Enum.HighlightDepthMode.AlwaysOnTop; highlight.Parent=screenGui
                pinkHighlights[player]=highlight
            end
            local color=highlightColor(state.superSpecialHighlightColor,Color3.fromRGB(255,155,205))
            local fillTransparency=state.espHighlightStyle=="Hard" and 1 or math.clamp(espTransparency-0.08,0,0.88)
            local outlineColor=color:Lerp(Color3.new(1,1,1),0.35)
            local outlineTransparency=state.espHighlightStyle=="Hard" and math.clamp(espTransparency-0.7,0,0.3) or 0.48
            if highlight.FillColor~=color then highlight.FillColor=color end
            if highlight.FillTransparency~=fillTransparency then highlight.FillTransparency=fillTransparency end
            if highlight.OutlineColor~=outlineColor then highlight.OutlineColor=outlineColor end
            if highlight.OutlineTransparency~=outlineTransparency then highlight.OutlineTransparency=outlineTransparency end
        end
        local function watchPinkPlayer(player)
            if player==LocalPlayer or pinkConnections[player] then return end
            pinkConnections[player]=track(player.CharacterAdded:Connect(function() task.defer(function() applyPinkHighlight(player) end) end))
            applyPinkHighlight(player)
        end
        local function setPinkNames(names)
            table.clear(state.pinkHighlightNames)
            if type(names)=="table" then for _,name in ipairs(names) do if type(name)=="string" then state.pinkHighlightNames[name]=true end end end
            for player in pairs(pinkHighlights) do removePinkHighlight(player) end
            for _,player in ipairs(Players:GetPlayers()) do watchPinkPlayer(player); applyPinkHighlight(player) end
            refreshPinkStatus(); refreshESP()
        end
        local function addPinkPlayer()
            local player=findGotoPlayer(pinkBox.Text)
            if not player then pinkBox.Text="Player not found"; return end
            if state.assignExclusiveHighlight then state.assignExclusiveHighlight(player.Name,"Super Special")
            else state.pinkHighlightNames[player.Name]=true; watchPinkPlayer(player); applyPinkHighlight(player); refreshPinkStatus(); refreshESP() end
            pinkBox.Text=""
        end
        pinkAdd.MouseButton1Click:Connect(addPinkPlayer)
        pinkRemove.MouseButton1Click:Connect(function()
            local query=pinkBox.Text:match("^%s*(.-)%s*$"):lower(); local removedName=nil
            if query=="" then pinkBox.Text="Enter a player name"; return end
            local player=findGotoPlayer(query)
            if player and state.pinkHighlightNames[player.Name] then removedName=player.Name end
            if not removedName then for name in pairs(state.pinkHighlightNames) do if name:lower():sub(1,#query)==query then removedName=name; break end end end
            if removedName then
                state.pinkHighlightNames[removedName]=nil
                for playerKey in pairs(pinkHighlights) do if playerKey.Name==removedName then removePinkHighlight(playerKey) end end
            end
            pinkBox.Text=""; refreshPinkStatus(); refreshESP()
            if state.blackHighlightApi.refresh then state.blackHighlightApi.refresh() end
        end)
        pinkBox.FocusLost:Connect(function(enterPressed) if enterPressed then addPinkPlayer() end end)
        track(Players.PlayerAdded:Connect(function(player) watchPinkPlayer(player); refreshPinkStatus() end))
        track(Players.PlayerRemoving:Connect(function(player)
            removePinkHighlight(player); task.defer(refreshPinkStatus)
        end))
        for _,player in ipairs(Players:GetPlayers()) do watchPinkPlayer(player) end
        state.pinkHighlightApi.getNames=function()
            local names={}; for name in pairs(state.pinkHighlightNames) do table.insert(names,name) end; return names
        end
        state.pinkHighlightApi.setNames=setPinkNames
        state.pinkHighlightApi.refresh=function()
            for _,player in ipairs(Players:GetPlayers()) do applyPinkHighlight(player) end
        end
        state.pinkHighlightApi.setColor=function(value)
            local clean=tostring(value or ""):gsub("#",""):upper()
            if #clean~=6 or not tonumber(clean,16) then return false end
            state.superSpecialHighlightColor="#"..clean; superColorBox.Text=state.superSpecialHighlightColor
            clearESP(); refreshESP(); state.pinkHighlightApi.refresh(); return true
        end
        superColorBox.FocusLost:Connect(function()
            if not state.pinkHighlightApi.setColor(superColorBox.Text) then superColorBox.Text=state.superSpecialHighlightColor end
        end)
        state.pinkHighlightApi.refreshColor=function() superColorBox.Text=state.superSpecialHighlightColor end
        registerHighlightListWindow(state.pinkHighlightApi,pinkList,"Super Special Highlights","SSH",function() return pinkListOpen end,refreshPinkStatus)
        local clearPinkButton=create("TextButton",{Size=UDim2.new(1,0,0,28),BackgroundColor3=Color3.fromRGB(120,65,92),
            BorderSizePixel=0,Text="Clear Super Special Highlights",TextColor3=Color3.fromRGB(240,235,245),TextSize=11,
            Font=Enum.Font.GothamSemibold,LayoutOrder=nextOrder(),Parent=currentSection})
        create("UICorner",{CornerRadius=UDim.new(0,6),Parent=clearPinkButton})
        clearPinkButton.MouseButton1Click:Connect(function()
            setPinkNames({}); clearPinkButton.Text="Pink highlights cleared"
            task.delay(1,function() if clearPinkButton.Parent then clearPinkButton.Text="Clear Super Special Highlights" end end)
        end)
        addCleanup(function() for player in pairs(pinkHighlights) do removePinkHighlight(player) end end)
    end

    sectionLabel("High Priority Player Highlights",nextOrder())
    do
        local blackHighlights={}
        local blackConnections={}
        local highPriorityColorRow=rowFrame(nextOrder(),28)
        create("TextLabel",{Size=UDim2.new(0,84,1,0),BackgroundTransparency=1,Text="Highlight Color",
            TextColor3=Color3.fromRGB(190,180,205),TextSize=10,Font=Enum.Font.Gotham,
            TextXAlignment=Enum.TextXAlignment.Left,Parent=highPriorityColorRow})
        local highPriorityColorBox=styledBox(highPriorityColorRow,{Size=UDim2.new(1,-88,0,26),Position=UDim2.new(0,88,0,0),
            Text=state.highPriorityHighlightColor,PlaceholderText="#RRGGBB"})
        local blackRow=rowFrame(nextOrder(),30)
        local blackBox=styledBox(blackRow,{Size=UDim2.new(1,-72,0,26),Text="",PlaceholderText="High Priority username/display name"})
        local blackAdd=create("TextButton",{Size=UDim2.new(0,30,0,26),Position=UDim2.new(1,-64,0,0),
            BackgroundColor3=Color3.fromRGB(145,38,62),BorderSizePixel=0,Text="+",TextColor3=Color3.new(1,1,1),TextSize=18,Font=Enum.Font.GothamBold,Parent=blackRow})
        local blackRemove=create("TextButton",{Size=UDim2.new(0,30,0,26),Position=UDim2.new(1,-30,0,0),
            BackgroundColor3=Color3.fromRGB(95,55,60),BorderSizePixel=0,Text="-",TextColor3=Color3.new(1,1,1),TextSize=18,Font=Enum.Font.GothamBold,Parent=blackRow})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=blackAdd}); create("UICorner",{CornerRadius=UDim.new(0,5),Parent=blackRemove})
        local blackStatus=create("TextButton",{Size=UDim2.new(1,0,0,24),BackgroundColor3=Color3.fromRGB(38,34,50),
            BorderSizePixel=0,Text=">  Highlighted Players (0)",
            TextColor3=Color3.fromRGB(235,120,145),TextSize=10,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,
            LayoutOrder=nextOrder(),Parent=currentSection})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=blackStatus})
        create("UIPadding",{PaddingLeft=UDim.new(0,8),Parent=blackStatus})
        local blackList=create("Frame",{Size=UDim2.new(1,0,0,0),AutomaticSize=Enum.AutomaticSize.Y,
            BackgroundTransparency=1,Visible=false,LayoutOrder=nextOrder(),Parent=currentSection})
        create("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,3),Parent=blackList})
        local blackListOpen=false
        local removeBlackHighlight
        local function refreshBlackStatus()
            local online,offline={},{}
            for name in pairs(state.blackHighlightNames) do table.insert(Players:FindFirstChild(name) and online or offline,name) end
            table.sort(online,function(a,b) return a:lower()<b:lower() end)
            table.sort(offline,function(a,b) return a:lower()<b:lower() end)
            renderHighlightRoster(blackList,online,offline,Color3.fromRGB(235,120,145),function(name)
                state.blackHighlightNames[name]=nil
                for playerKey in pairs(blackHighlights) do if playerKey.Name==name then removeBlackHighlight(playerKey) end end
                refreshBlackStatus(); refreshESP()
            end,blackListOpen or state.blackHighlightApi.listDetached)
            blackStatus.Text=(blackListOpen and "v  " or ">  ").."Highlighted Players ("..(#online+#offline)..")"
        end
        blackStatus.MouseButton1Click:Connect(function()
            if state.blackHighlightApi.listDetached then state.blackHighlightApi.openList(); return end
            blackListOpen=not blackListOpen; blackList.Visible=blackListOpen; refreshBlackStatus()
        end)
        removeBlackHighlight=function(player)
            local highlight=blackHighlights[player]; if highlight and highlight.Parent then highlight:Destroy() end; blackHighlights[player]=nil
        end
        local function applyBlackHighlight(player)
            local character=player and player.Character
            if state.namedHighlightsSuppressed or not player or not state.blackHighlightNames[player.Name] or yellowNames[player.Name]
                or state.pinkHighlightNames[player.Name] or not character then
                if player then removeBlackHighlight(player) end
                return
            end
            local highlight=blackHighlights[player]
            if not highlight or not highlight.Parent or highlight.Adornee~=character then
                removeBlackHighlight(player)
                highlight=Instance.new("Highlight")
                highlight.Name="LucidBlackPlayerHighlight"; highlight.Adornee=character
                highlight.DepthMode=Enum.HighlightDepthMode.AlwaysOnTop; highlight.Parent=screenGui
                blackHighlights[player]=highlight
            end
            local color=highlightColor(state.highPriorityHighlightColor,Color3.fromRGB(205,35,75))
            local fillTransparency=state.espHighlightStyle=="Hard" and 1 or math.clamp(espTransparency,0,0.9)
            local outlineColor=color:Lerp(Color3.new(1,1,1),0.35)
            local outlineTransparency=state.espHighlightStyle=="Hard" and math.clamp(espTransparency-0.7,0,0.3) or 0.5
            if highlight.FillColor~=color then highlight.FillColor=color end
            if highlight.FillTransparency~=fillTransparency then highlight.FillTransparency=fillTransparency end
            if highlight.OutlineColor~=outlineColor then highlight.OutlineColor=outlineColor end
            if highlight.OutlineTransparency~=outlineTransparency then highlight.OutlineTransparency=outlineTransparency end
        end
        local function watchBlackPlayer(player)
            if player==LocalPlayer or blackConnections[player] then return end
            blackConnections[player]=track(player.CharacterAdded:Connect(function() task.defer(function() applyBlackHighlight(player) end) end)); applyBlackHighlight(player)
        end
        local function setBlackNames(names)
            table.clear(state.blackHighlightNames)
            if type(names)=="table" then for _,name in ipairs(names) do if type(name)=="string" then state.blackHighlightNames[name]=true end end end
            for player in pairs(blackHighlights) do removeBlackHighlight(player) end
            for _,player in ipairs(Players:GetPlayers()) do watchBlackPlayer(player); applyBlackHighlight(player) end
            refreshBlackStatus(); refreshESP()
        end
        local function addBlackPlayer()
            local player=findGotoPlayer(blackBox.Text)
            if not player then blackBox.Text="Player not found"; return end
            if state.assignExclusiveHighlight then state.assignExclusiveHighlight(player.Name,"High Priority")
            else state.blackHighlightNames[player.Name]=true; watchBlackPlayer(player); applyBlackHighlight(player); refreshBlackStatus(); refreshESP() end
            blackBox.Text=""
        end
        blackAdd.MouseButton1Click:Connect(addBlackPlayer)
        blackRemove.MouseButton1Click:Connect(function()
            local query=blackBox.Text:match("^%s*(.-)%s*$"):lower(); local removedName=nil
            if query=="" then blackBox.Text="Enter a player name"; return end
            local player=findGotoPlayer(query); if player and state.blackHighlightNames[player.Name] then removedName=player.Name end
            if not removedName then for name in pairs(state.blackHighlightNames) do if name:lower():sub(1,#query)==query then removedName=name; break end end end
            if removedName then state.blackHighlightNames[removedName]=nil; for playerKey in pairs(blackHighlights) do if playerKey.Name==removedName then removeBlackHighlight(playerKey) end end end
            blackBox.Text=""; refreshBlackStatus(); refreshESP()
        end)
        blackBox.FocusLost:Connect(function(enterPressed) if enterPressed then addBlackPlayer() end end)
        track(Players.PlayerAdded:Connect(function(player) watchBlackPlayer(player); refreshBlackStatus() end))
        track(Players.PlayerRemoving:Connect(function(player)
            removeBlackHighlight(player); task.defer(refreshBlackStatus)
        end))
        for _,player in ipairs(Players:GetPlayers()) do watchBlackPlayer(player) end
        state.blackHighlightApi.getNames=function() local names={}; for name in pairs(state.blackHighlightNames) do table.insert(names,name) end; return names end
        state.blackHighlightApi.setNames=setBlackNames
        state.blackHighlightApi.refresh=function() for _,player in ipairs(Players:GetPlayers()) do applyBlackHighlight(player) end end
        state.blackHighlightApi.setColor=function(value)
            local clean=tostring(value or ""):gsub("#",""):upper()
            if #clean~=6 or not tonumber(clean,16) then return false end
            state.highPriorityHighlightColor="#"..clean; highPriorityColorBox.Text=state.highPriorityHighlightColor
            clearESP(); refreshESP(); state.blackHighlightApi.refresh(); return true
        end
        highPriorityColorBox.FocusLost:Connect(function()
            if not state.blackHighlightApi.setColor(highPriorityColorBox.Text) then highPriorityColorBox.Text=state.highPriorityHighlightColor end
        end)
        state.blackHighlightApi.refreshColor=function() highPriorityColorBox.Text=state.highPriorityHighlightColor end
        registerHighlightListWindow(state.blackHighlightApi,blackList,"High Priority Highlights","HPH",function() return blackListOpen end,refreshBlackStatus)
        local clearBlackButton=create("TextButton",{Size=UDim2.new(1,0,0,28),BackgroundColor3=Color3.fromRGB(105,35,52),BorderSizePixel=0,
            Text="Clear High Priority Highlights",TextColor3=Color3.fromRGB(240,220,225),TextSize=11,Font=Enum.Font.GothamSemibold,LayoutOrder=nextOrder(),Parent=currentSection})
        create("UICorner",{CornerRadius=UDim.new(0,6),Parent=clearBlackButton})
        clearBlackButton.MouseButton1Click:Connect(function() setBlackNames({}); clearBlackButton.Text="High Priority highlights cleared"; task.delay(1,function() if clearBlackButton.Parent then clearBlackButton.Text="Clear High Priority Highlights" end end) end)
        addCleanup(function() for player in pairs(blackHighlights) do removeBlackHighlight(player) end end)
    end

    sectionLabel("Exploiter Player Highlights",nextOrder())
    do
        local exploiterHighlights={}
        local exploiterConnections={}
        local exploiterColorRow=rowFrame(nextOrder(),28)
        create("TextLabel",{Size=UDim2.new(0,84,1,0),BackgroundTransparency=1,Text="Highlight Color",
            TextColor3=Color3.fromRGB(190,180,205),TextSize=10,Font=Enum.Font.Gotham,
            TextXAlignment=Enum.TextXAlignment.Left,Parent=exploiterColorRow})
        local exploiterColorBox=styledBox(exploiterColorRow,{Size=UDim2.new(1,-88,0,26),Position=UDim2.new(0,88,0,0),
            Text=state.exploiterHighlightColor,PlaceholderText="#RRGGBB"})
        local exploiterRow=rowFrame(nextOrder(),30)
        local exploiterBox=styledBox(exploiterRow,{Size=UDim2.new(1,-72,0,26),Text="",PlaceholderText="Exploiter username/display name"})
        local exploiterAdd=create("TextButton",{Size=UDim2.new(0,30,0,26),Position=UDim2.new(1,-64,0,0),
            BackgroundColor3=Color3.fromRGB(190,85,35),BorderSizePixel=0,Text="+",TextColor3=Color3.new(1,1,1),TextSize=18,Font=Enum.Font.GothamBold,Parent=exploiterRow})
        local exploiterRemove=create("TextButton",{Size=UDim2.new(0,30,0,26),Position=UDim2.new(1,-30,0,0),
            BackgroundColor3=Color3.fromRGB(100,62,45),BorderSizePixel=0,Text="-",TextColor3=Color3.new(1,1,1),TextSize=18,Font=Enum.Font.GothamBold,Parent=exploiterRow})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=exploiterAdd}); create("UICorner",{CornerRadius=UDim.new(0,5),Parent=exploiterRemove})
        local exploiterStatus=create("TextButton",{Size=UDim2.new(1,0,0,24),BackgroundColor3=Color3.fromRGB(48,36,32),
            BorderSizePixel=0,Text=">  Highlighted Players (0)",TextColor3=Color3.fromRGB(255,145,85),TextSize=10,
            Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=nextOrder(),Parent=currentSection})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=exploiterStatus})
        create("UIPadding",{PaddingLeft=UDim.new(0,8),Parent=exploiterStatus})
        local exploiterList=create("Frame",{Size=UDim2.new(1,0,0,0),AutomaticSize=Enum.AutomaticSize.Y,
            BackgroundTransparency=1,Visible=false,LayoutOrder=nextOrder(),Parent=currentSection})
        create("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,3),Parent=exploiterList})
        local exploiterListOpen=false
        local removeExploiterHighlight
        local function refreshExploiterStatus()
            local online,offline={},{ }
            for name in pairs(state.orangeHighlightNames) do table.insert(Players:FindFirstChild(name) and online or offline,name) end
            table.sort(online,function(a,b) return a:lower()<b:lower() end)
            table.sort(offline,function(a,b) return a:lower()<b:lower() end)
            renderHighlightRoster(exploiterList,online,offline,Color3.fromRGB(255,145,85),function(name)
                state.orangeHighlightNames[name]=nil
                for playerKey in pairs(exploiterHighlights) do if playerKey.Name==name then removeExploiterHighlight(playerKey) end end
                refreshExploiterStatus(); refreshESP()
            end,exploiterListOpen or state.orangeHighlightApi.listDetached)
            exploiterStatus.Text=(exploiterListOpen and "v  " or ">  ").."Highlighted Players ("..(#online+#offline)..")"
        end
        exploiterStatus.MouseButton1Click:Connect(function()
            if state.orangeHighlightApi.listDetached then state.orangeHighlightApi.openList(); return end
            exploiterListOpen=not exploiterListOpen; exploiterList.Visible=exploiterListOpen; refreshExploiterStatus()
        end)
        removeExploiterHighlight=function(player)
            local highlight=exploiterHighlights[player]
            if highlight and highlight.Parent then highlight:Destroy() end
            exploiterHighlights[player]=nil
        end
        local function applyExploiterHighlight(player)
            local character=player and player.Character
            if state.namedHighlightsSuppressed or not player or not state.orangeHighlightNames[player.Name]
                or yellowNames[player.Name] or state.pinkHighlightNames[player.Name] or state.blackHighlightNames[player.Name]
                or not character then
                if player then removeExploiterHighlight(player) end
                return
            end
            local highlight=exploiterHighlights[player]
            if not highlight or not highlight.Parent or highlight.Adornee~=character then
                removeExploiterHighlight(player)
                highlight=Instance.new("Highlight")
                highlight.Name="LucidExploiterPlayerHighlight"; highlight.Adornee=character
                highlight.DepthMode=Enum.HighlightDepthMode.AlwaysOnTop; highlight.Parent=screenGui
                exploiterHighlights[player]=highlight
            end
            local color=highlightColor(state.exploiterHighlightColor,Color3.fromRGB(255,122,53))
            local fillTransparency=state.espHighlightStyle=="Hard" and 1 or math.clamp(espTransparency,0,0.9)
            local outlineColor=color:Lerp(Color3.new(1,1,1),0.35)
            local outlineTransparency=state.espHighlightStyle=="Hard" and math.clamp(espTransparency-0.7,0,0.3) or 0.5
            if highlight.FillColor~=color then highlight.FillColor=color end
            if highlight.FillTransparency~=fillTransparency then highlight.FillTransparency=fillTransparency end
            if highlight.OutlineColor~=outlineColor then highlight.OutlineColor=outlineColor end
            if highlight.OutlineTransparency~=outlineTransparency then highlight.OutlineTransparency=outlineTransparency end
        end
        local function watchExploiterPlayer(player)
            if player==LocalPlayer or exploiterConnections[player] then return end
            exploiterConnections[player]=track(player.CharacterAdded:Connect(function()
                task.defer(function() applyExploiterHighlight(player) end)
            end))
            applyExploiterHighlight(player)
        end
        local function setExploiterNames(names)
            table.clear(state.orangeHighlightNames)
            if type(names)=="table" then
                for _,name in ipairs(names) do if type(name)=="string" then state.orangeHighlightNames[name]=true end end
            end
            for player in pairs(exploiterHighlights) do removeExploiterHighlight(player) end
            for _,player in ipairs(Players:GetPlayers()) do watchExploiterPlayer(player); applyExploiterHighlight(player) end
            refreshExploiterStatus(); refreshESP()
        end
        local function addExploiterPlayer()
            local player=findGotoPlayer(exploiterBox.Text)
            if not player then exploiterBox.Text="Player not found"; return end
            if state.assignExclusiveHighlight then state.assignExclusiveHighlight(player.Name,"Exploiter")
            else state.orangeHighlightNames[player.Name]=true; watchExploiterPlayer(player); applyExploiterHighlight(player); refreshExploiterStatus(); refreshESP() end
            exploiterBox.Text=""
        end
        exploiterAdd.MouseButton1Click:Connect(addExploiterPlayer)
        exploiterRemove.MouseButton1Click:Connect(function()
            local query=exploiterBox.Text:match("^%s*(.-)%s*$"):lower(); local removedName=nil
            if query=="" then exploiterBox.Text="Enter a player name"; return end
            local player=findGotoPlayer(query); if player and state.orangeHighlightNames[player.Name] then removedName=player.Name end
            if not removedName then
                for name in pairs(state.orangeHighlightNames) do if name:lower():sub(1,#query)==query then removedName=name; break end end
            end
            if removedName then
                state.orangeHighlightNames[removedName]=nil
                for playerKey in pairs(exploiterHighlights) do if playerKey.Name==removedName then removeExploiterHighlight(playerKey) end end
            end
            exploiterBox.Text=""; refreshExploiterStatus(); refreshESP()
        end)
        exploiterBox.FocusLost:Connect(function(enterPressed) if enterPressed then addExploiterPlayer() end end)
        track(Players.PlayerAdded:Connect(function(player) watchExploiterPlayer(player); refreshExploiterStatus() end))
        track(Players.PlayerRemoving:Connect(function(player) removeExploiterHighlight(player); task.defer(refreshExploiterStatus) end))
        for _,player in ipairs(Players:GetPlayers()) do watchExploiterPlayer(player) end
        state.orangeHighlightApi.getNames=function()
            local names={}; for name in pairs(state.orangeHighlightNames) do table.insert(names,name) end; return names
        end
        state.orangeHighlightApi.setNames=setExploiterNames
        state.orangeHighlightApi.refresh=function() for _,player in ipairs(Players:GetPlayers()) do applyExploiterHighlight(player) end end
        state.orangeHighlightApi.setColor=function(value)
            local clean=tostring(value or ""):gsub("#",""):upper()
            if #clean~=6 or not tonumber(clean,16) then return false end
            state.exploiterHighlightColor="#"..clean
            state.orangeHighlightApi.refreshColor()
            clearESP(); refreshESP(); state.orangeHighlightApi.refresh(); return true
        end
        exploiterColorBox.FocusLost:Connect(function()
            if not state.orangeHighlightApi.setColor(exploiterColorBox.Text) then exploiterColorBox.Text=state.exploiterHighlightColor end
        end)
        registerHighlightListWindow(state.orangeHighlightApi,exploiterList,"Exploiter Highlights","EH",function() return exploiterListOpen end,refreshExploiterStatus)
        local clearExploiterButton=create("TextButton",{Size=UDim2.new(1,0,0,28),BackgroundColor3=Color3.fromRGB(120,58,32),BorderSizePixel=0,
            Text="Clear Exploiter Highlights",TextColor3=Color3.fromRGB(245,225,215),TextSize=11,Font=Enum.Font.GothamSemibold,LayoutOrder=nextOrder(),Parent=currentSection})
        clearExploiterButton:SetAttribute("LucidKeepColors",true)
        create("UICorner",{CornerRadius=UDim.new(0,6),Parent=clearExploiterButton})
        local function linearChannel(channel)
            if channel<=0.04045 then return channel/12.92 end
            return ((channel+0.055)/1.055)^2.4
        end
        state.orangeHighlightApi.refreshColor=function()
            exploiterColorBox.Text=state.exploiterHighlightColor
            local color=highlightColor(state.exploiterHighlightColor,Color3.fromRGB(255,122,53))
            local luminance=0.2126*linearChannel(color.R)+0.7152*linearChannel(color.G)+0.0722*linearChannel(color.B)
            clearExploiterButton.BackgroundColor3=color
            clearExploiterButton.TextColor3=luminance>0.179 and Color3.new(0,0,0) or Color3.new(1,1,1)
        end
        state.orangeHighlightApi.refreshColor()
        clearExploiterButton.MouseButton1Click:Connect(function()
            setExploiterNames({}); clearExploiterButton.Text="Exploiter highlights cleared"
            task.delay(1,function() if clearExploiterButton.Parent then clearExploiterButton.Text="Clear Exploiter Highlights" end end)
        end)
        addCleanup(function() for player in pairs(exploiterHighlights) do removeExploiterHighlight(player) end end)
    end

    -- A player belongs to exactly one named-highlight list. Besides fixing the
    -- visible priority conflict, this keeps offline/profile data consistent.
    state.assignExclusiveHighlight=function(playerName,targetType)
        playerName=tostring(playerName or ""):match("^%s*(.-)%s*$")
        if playerName=="" then return false end
        local targetKey=tostring(targetType or ""):lower()
        local lists={
            {key="special",label="Special",api=state.yellowHighlightApi},
            {key="super special",label="Super Special",api=state.pinkHighlightApi},
            {key="high priority",label="High Priority",api=state.blackHighlightApi},
            {key="exploiter",label="Exploiter",api=state.orangeHighlightApi},
        }
        local targetFound=false
        for _,entry in ipairs(lists) do
            local names=entry.api.getNames and entry.api.getNames() or {}
            local nextNames={}
            for _,savedName in ipairs(names) do
                if savedName:lower()~=playerName:lower() then table.insert(nextNames,savedName) end
            end
            if entry.key==targetKey then
                table.insert(nextNames,playerName); targetFound=true
            end
            if entry.api.setNames then entry.api.setNames(nextNames) end
        end
        if not targetFound then return false end
        if state.persistHighlightChange then state.persistHighlightChange(playerName,targetType) end
        return true
    end

    task.spawn(function()
        while running and screenGui.Parent do
            if mode ~= "off" then
                refreshESP()
                local localRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
                for player, data in pairs(holders) do
                    if data.label and data.root and data.root.Parent then
                        local distance = localRoot and math.floor((localRoot.Position-data.root.Position).Magnitude) or 0
                        local humanoid=player.Character and player.Character:FindFirstChildOfClass("Humanoid")
                        local health=humanoid and math.floor(humanoid.Health+0.5) or 0
                        data.label.Text=espShowDetails and (player.Name.." | "..distance.." studs | HP "..health) or player.Name
                    end
                end
            end
            task.wait(state.lowPerformanceMode and 0.8 or 0.35)
        end
    end)

    addCleanup(function()
        running=false
        mode="off"
        clearESP()
        for player in pairs(yellowHighlights) do removeYellowHighlight(player) end
    end)
end

initializePlayerESP()
end

initializeTeleportAndESP()

useCategory("Teleport & Coordinates")
sectionLabel("Respawn at Death Position", nextOrder())
local spawnDelayRow = rowFrame(nextOrder(), 30)
create("TextLabel", {
    Size = UDim2.new(0, 92, 1, 0), BackgroundTransparency = 1,
    Text = "Respawn delay:", TextColor3 = Color3.fromRGB(210, 210, 220),
    TextSize = 11, Font = Enum.Font.Gotham,
    TextXAlignment = Enum.TextXAlignment.Left, Parent = spawnDelayRow,
})
local spawnDelayBox = styledBox(spawnDelayRow, {
    Size = UDim2.new(0, 70, 0, 24), Position = UDim2.new(0, 98, 0.5, -12),
    Text = "0.1", PlaceholderText = "seconds",
})

local spawnpointCFrame = nil
createToggle("Return Where I Died", nextOrder(), false, function(on)
    if on then
        local delayValue = tonumber(spawnDelayBox.Text)
        if not delayValue or delayValue < 0 then delayValue = 0.1 end
        state.spawnpointDelay = delayValue
        spawnDelayBox.Text = tostring(delayValue)
        local character = LocalPlayer.Character
        local root = character and character:FindFirstChild("HumanoidRootPart")
        state.spawnpointEnabled = true
        state.spawnpointLastAliveCFrame = root and root.CFrame or nil
        state.spawnpointCapturedCharacter = nil
        spawnpointCFrame = nil
        notifyLucid("Death respawn armed","Your next death position will become the respawn point",Color3.fromRGB(75,210,120))
    else
        state.spawnpointEnabled = false
        spawnpointCFrame = nil
        state.spawnpointLastAliveCFrame = nil
        state.spawnpointCapturedCharacter = nil
    end
end)
spawnDelayBox.FocusLost:Connect(function()
    local value = tonumber(spawnDelayBox.Text)
    if value and value >= 0 then state.spawnpointDelay = value end
    spawnDelayBox.Text = tostring(state.spawnpointDelay)
end)
addCleanup(function()
    state.spawnpointEnabled = false
    spawnpointCFrame = nil
    state.spawnpointLastAliveCFrame = nil
    state.spawnpointCapturedCharacter = nil
end)
track(LocalPlayer.CharacterRemoving:Connect(function(character)
    if state.spawnpointEnabled and state.spawnpointCapturedCharacter~=character then
        local root=character:FindFirstChild("HumanoidRootPart")
        spawnpointCFrame=(root and root.CFrame) or state.spawnpointLastAliveCFrame
        state.spawnpointCapturedCharacter=character
    end
end))

-- ════════════════════════════════════════════════════════════
--  CREDIT FOOTER
-- ════════════════════════════════════════════════════════════
statusLabelRef = create("TextLabel", {
    Size                   = UDim2.new(1, 0, 0, 16),
    AutomaticSize          = Enum.AutomaticSize.Y,
    TextWrapped            = true,
    BackgroundTransparency = 1,
    Text                   = "Anti-AFK",
    TextColor3             = Color3.fromRGB(80, 225, 125),
    TextSize               = 10,
    Font                   = Enum.Font.Gotham,
    TextXAlignment         = Enum.TextXAlignment.Center,
    LayoutOrder            = 999,
    Parent                 = content,
})
refreshFeatureStatus()

-- ════════════════════════════════════════════════════════════
--  RUNTIME LOOPS (consolidated into single Heartbeat)
-- ════════════════════════════════════════════════════════════

-- IY float/platform implementation adapted for Lucid lifecycle management.
local airPlatform = nil
local AIR_BASE_OFFSET = -3.1
local airPlatformY = nil
local airQDown = false
local airEDown = false

local function removeStaleFloatPads()
    local char = LocalPlayer.Character
    if char then
        for _, name in ipairs({ "LucidFloatPlatform", "AirWalkPlatform" }) do
            local stale = char:FindFirstChild(name)
            if stale and stale ~= airPlatform then stale:Destroy() end
        end
    end
    local oldWorkspacePad = workspace:FindFirstChild("AirWalkPlatform")
    if oldWorkspacePad and oldWorkspacePad ~= airPlatform then oldWorkspacePad:Destroy() end
    local oldLucidPad = workspace:FindFirstChild("LucidFloatPlatform")
    if oldLucidPad and oldLucidPad ~= airPlatform then oldLucidPad:Destroy() end
end
removeStaleFloatPads()

local function destroyPlatform()
    if airPlatform and airPlatform.Parent then
        airPlatform:Destroy()
    end
    airPlatform = nil
    airPlatformY = nil
    removeStaleFloatPads()
    airQDown, airEDown = false, false
end
addCleanup(destroyPlatform)

local function ensurePlatform()
    if airPlatform and airPlatform.Parent then return end
    local char = LocalPlayer.Character
    if not char then return end
    local root = char:FindFirstChild("HumanoidRootPart")
    if not root then return end
    local old = char:FindFirstChild("LucidFloatPlatform")
    if old then old:Destroy() end
    airPlatform = Instance.new("Part")
    airPlatform.Name = "LucidFloatPlatform"
    airPlatform.Size = Vector3.new(2, 0.2, 1.5)
    airPlatform.Anchored = true
    airPlatform.CanCollide = false
    airPlatform.CanTouch = false
    airPlatform.CanQuery = false
    airPlatform.Massless = true
    airPlatform.Transparency = 1
    airPlatform.CastShadow = false
    -- Keep the pad outside the character model. Character controllers and
    -- noclip scripts commonly rewrite or move descendants of the character.
    airPlatform.Parent = workspace
    airPlatformY = root.Position.Y + AIR_BASE_OFFSET
end

-- Optional physical floor: leave ordinary walking/jumping to the Humanoid.
-- Keep all new runtime bookkeeping out of profile values and root locals.
do
    local boundRoot, lastPosition, lastFootOffset
    local api = {}
    state.airWalkPlatformApi = api
    function api.reset()
        destroyPlatform()
        boundRoot, lastPosition, lastFootOffset = nil, nil, nil
    end
    local function footOffset(character, root, humanoid)
        local offset = root.Size.Y * 0.5 + math.max(humanoid.HipHeight, 0)
        if humanoid.RigType == Enum.HumanoidRigType.R6 then
            local leg = character:FindFirstChild("Left Leg") or character:FindFirstChild("Right Leg")
            offset = offset + (leg and leg.Size.Y or 2)
        end
        return offset
    end
    function api.step(dt)
        local character = LocalPlayer.Character
        local root = character and character:FindFirstChild("HumanoidRootPart")
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        if not root or not humanoid or humanoid.Health <= 0 then
            if airPlatform then api.reset() end
            return
        end
        -- Do not put a collider into a vehicle, flight, ragdoll or anchored pose.
        -- Rebase at the current feet when ordinary movement resumes.
        local motionState = humanoid:GetState()
        if state.flyEnabled or state.loopGotoEnabled or root.Anchored
            or humanoid.Sit or humanoid.SeatPart or humanoid.PlatformStand
            or motionState == Enum.HumanoidStateType.Physics
            or motionState == Enum.HumanoidStateType.Ragdoll then
            if airPlatform then api.reset() end
            return
        end
        local offset = footOffset(character, root, humanoid)
        local rebase = boundRoot ~= root or not airPlatform or airPlatform.Parent ~= workspace
            or lastFootOffset ~= offset or (lastPosition and (root.Position-lastPosition).Magnitude > 64)
        ensurePlatform()
        if not airPlatform then return end
        if airPlatform.Parent ~= workspace then airPlatform.Parent = workspace end
        if rebase then
            airPlatform.CanCollide = false
            -- Half the 0.5-stud thickness plus a small non-penetrating gap.
            airPlatformY = root.Position.Y - offset - 0.3
        end
        if state.noclipEnabled and airPlatform.CanCollide then
            airPlatform.CanCollide = false
        end
        local direction = 0
        if not UserInputService:GetFocusedTextBox() then
            direction = (airEDown and 1 or 0) - (airQDown and 1 or 0)
        end
        local delta = direction * 10 * math.clamp(tonumber(dt) or 0, 0, 0.1)
        airPlatformY = airPlatformY + delta
        if state.noclipEnabled or delta ~= 0 then
            local verticalShift = delta
            if state.noclipEnabled then
                verticalShift = airPlatformY + offset + 0.3 - root.Position.Y
            end
            root.CFrame = root.CFrame + Vector3.new(0, verticalShift, 0)
            local velocity = root.AssemblyLinearVelocity
            root.AssemblyLinearVelocity = Vector3.new(velocity.X, 0, velocity.Z)
        end
        if airPlatform.Size.X ~= 8 or airPlatform.Size.Y ~= 0.5 or airPlatform.Size.Z ~= 8 then
            airPlatform.Size = Vector3.new(8, 0.5, 8)
        end
        if not airPlatform.Anchored then airPlatform.Anchored = true end
        if airPlatform.Transparency ~= 0.85 then airPlatform.Transparency = 0.85 end
        local position = airPlatform.CFrame.Position
        if position.X ~= root.Position.X or position.Y ~= airPlatformY or position.Z ~= root.Position.Z then
            airPlatform.CFrame = CFrame.new(root.Position.X, airPlatformY, root.Position.Z)
        end
        if not state.noclipEnabled and not airPlatform.CanCollide then
            airPlatform.CanCollide = true
        end
        boundRoot, lastPosition, lastFootOffset = root, root.Position, offset
    end
    addCleanup(api.reset)
end

local function repairPlatform(_, dt)
    if not state.airWalkEnabled then return end
    if state.airWalkPlatformMode then
        state.airWalkPlatformApi.step(dt)
        return
    end
    local char = LocalPlayer.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if not char or not root then return end

    if not airPlatform or airPlatform.Parent ~= workspace then
        destroyPlatform()
        ensurePlatform()
    end
    if not airPlatform then return end

    -- Character controllers and Lucid Noclip may rewrite descendant collision
    -- properties. Restore the float pad immediately before physics simulation.
    airPlatform.Anchored = true
    -- The pad is now a position marker only. Collidable client parts can create
    -- enormous R15 solver impulses, so AirWalk no longer relies on collision.
    airPlatform.CanCollide = false
    airPlatform.Transparency = 1
    pcall(function() airPlatform.CollisionGroup = "Default" end)
    if not airPlatformY then airPlatformY = root.Position.Y + AIR_BASE_OFFSET end
    airPlatform.CFrame = CFrame.new(root.Position.X, airPlatformY, root.Position.Z)
end

track(RunService.Stepped:Connect(repairPlatform))

local function enforceNoclip()
    if not state.noclipEnabled then return end
    local char = LocalPlayer.Character
    if not char then return end
    for _, part in ipairs(char:GetDescendants()) do
        if part:IsA("BasePart") and part ~= airPlatform then
            if noclipCollisionState[part] == nil then
                noclipCollisionState[part] = part.CanCollide
            end
            part.CanCollide = false
        end
    end
end

-- Noclip is enforced by the consolidated Heartbeat below. Keeping a second
-- Stepped scan doubled all character-descendant work without changing state.

track(UserInputService.InputBegan:Connect(function(input, processed)
    if not state.airWalkEnabled or UserInputService:GetFocusedTextBox() then return end
    if input.KeyCode == Enum.KeyCode.Q then airQDown = true end
    if input.KeyCode == Enum.KeyCode.E then airEDown = true end
end))
track(UserInputService.InputEnded:Connect(function(input)
    if input.KeyCode == Enum.KeyCode.Q then airQDown = false end
    if input.KeyCode == Enum.KeyCode.E then airEDown = false end
end))
track(UserInputService.WindowFocusReleased:Connect(function() airQDown, airEDown = false, false end))
track(UserInputService.TextBoxFocused:Connect(function() airQDown, airEDown = false, false end))

useCategory("Player")
sectionLabel("Character Recovery", nextOrder())
local recoveryRow = rowFrame(nextOrder(), 32)
local recoveryBtn = create("TextButton", {
    Size = UDim2.new(1, 0, 0, 28), BackgroundColor3 = Color3.fromRGB(85, 50, 65),
    BorderSizePixel = 0, Text = "Recover Character",
    TextColor3 = Color3.fromRGB(245, 225, 235), TextSize = 12,
    Font = Enum.Font.GothamSemibold, Parent = recoveryRow,
})
create("UICorner", { CornerRadius = UDim.new(0, 6), Parent = recoveryBtn })
do
local function installRagdollRecovery()
    local recoveryCharacter=nil
    local movement={}
    local observers={}
    local ragdollRemote=nil
    local nextLookup=0
    local nextRequest=0
    local pendingCharacter=nil
    local function bindRecovery(character)
        for _,connection in ipairs(observers) do connection:Disconnect() end
        table.clear(observers)
        recoveryCharacter=character; movement={}; nextRequest=0; pendingCharacter=nil
        if not character then return end
        task.spawn(function()
            local humanoid=character:WaitForChild("Humanoid",10)
            if not humanoid or recoveryCharacter~=character or not screenGui.Parent then return end
            local function remember()
                if pendingCharacter==character or character:FindFirstChild("Ragdoll")
                    or humanoid.PlatformStand or humanoid.Health<=0 then return end
                if humanoid.WalkSpeed>0 then movement.walkspeed=humanoid.WalkSpeed end
                if humanoid.JumpPower>0 then movement.jumpPower=humanoid.JumpPower end
                if humanoid.JumpHeight>0 then movement.jumpHeight=humanoid.JumpHeight end
            end
            remember()
            for _,property in ipairs({"WalkSpeed","JumpPower","JumpHeight","PlatformStand"}) do
                table.insert(observers,humanoid:GetPropertyChangedSignal(property):Connect(remember))
            end
        end)
    end
    track(LocalPlayer.CharacterAdded:Connect(bindRecovery))
    bindRecovery(LocalPlayer.Character)
    state.recoverRagdollState=function(character,humanoid)
        if not humanoid or humanoid.Health<=0 then return false end
        local remembered=recoveryCharacter==character and movement or {}
        local speed=state.walkspeedLocked and state.walkspeedValue or remembered.walkspeed
        local jumpPower,jumpHeight=remembered.jumpPower,remembered.jumpHeight
        local ragdoll=character:FindFirstChild("Ragdoll")
        if ragdoll and os.clock()>=nextRequest then
            -- Match the supplied module's RemoteEvent; requests target only our character.
            if not ragdollRemote or not ragdollRemote:IsDescendantOf(game) then
                ragdollRemote=nil
                if os.clock()>=nextLookup then
                    nextLookup=os.clock()+5
                    for _,container in ipairs({game:GetService("ReplicatedStorage"),character}) do
                        for _,item in ipairs(container:GetDescendants()) do
                            if item:IsA("ModuleScript") then
                                local remote=item:FindFirstChild("onRagdolled")
                                if remote and remote:IsA("RemoteEvent") then ragdollRemote=remote; break end
                            end
                        end
                        if ragdollRemote then break end
                    end
                end
            end
            nextRequest=os.clock()+2
            if ragdollRemote and pendingCharacter~=character then
                pendingCharacter=character
                pcall(function() ragdollRemote:FireServer(character,true) end)
                task.spawn(function()
                    local deadline=os.clock()+2
                    repeat task.wait(0.1) until not screenGui.Parent or recoveryCharacter~=character
                        or not ragdoll.Parent or os.clock()>=deadline
                    if screenGui.Parent and recoveryCharacter==character and not character:FindFirstChild("Ragdoll")
                        and humanoid.Parent and humanoid.Health>0 then
                        humanoid.WalkSpeed=state.walkspeedLocked and state.walkspeedValue or speed or humanoid.WalkSpeed
                        if state.jumpHeightLocked then
                            humanoid.JumpHeight=state.jumpHeightValue
                            if humanoid.UseJumpPower then humanoid.JumpPower=math.sqrt(2*workspace.Gravity*state.jumpHeightValue) end
                        else
                            if jumpPower then humanoid.JumpPower=jumpPower end
                            if jumpHeight then humanoid.JumpHeight=jumpHeight end
                        end
                    end
                    if pendingCharacter==character then pendingCharacter=nil end
                end)
            end
        end
        humanoid.Sit=false; humanoid.PlatformStand=false; humanoid.AutoRotate=true
        humanoid:SetStateEnabled(Enum.HumanoidStateType.GettingUp,true)
        humanoid:SetStateEnabled(Enum.HumanoidStateType.FallingDown,true)
        humanoid:SetStateEnabled(Enum.HumanoidStateType.Running,true)
        humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping,true)
        local playerGui=LocalPlayer:FindFirstChildOfClass("PlayerGui")
        if playerGui then
            for _,effect in ipairs(playerGui:GetChildren()) do
                if effect.Name=="TaserSeizureEffect" and effect:IsA("ScreenGui") then effect:Destroy() end
            end
        end
        if speed then humanoid.WalkSpeed=speed end
        if state.jumpHeightLocked then
            humanoid.JumpHeight=state.jumpHeightValue
            if humanoid.UseJumpPower then humanoid.JumpPower=math.sqrt(2*workspace.Gravity*state.jumpHeightValue) end
        else
            if remembered.jumpPower then humanoid.JumpPower=remembered.jumpPower end
            if remembered.jumpHeight then humanoid.JumpHeight=remembered.jumpHeight end
        end
        humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
        local camera=workspace.CurrentCamera
        local head=character:FindFirstChild("Head")
        if camera and camera.CameraType==Enum.CameraType.Custom and head and camera.CameraSubject==head then
            camera.CameraSubject=humanoid
        end
        return ragdoll~=nil
    end
    addCleanup(function()
        recoveryCharacter=nil
        for _,connection in ipairs(observers) do connection:Disconnect() end
        table.clear(observers)
        state.recoverRagdollState=nil
    end)
end
installRagdollRecovery()
end
state.recoverCharacter=function()
    if state.airWalkEnabled then fireAirWalk() end
    if state.noclipEnabled then fireNoclip() end
    restoreNoclipCollisions()
    destroyPlatform()
    local character = LocalPlayer.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    local root = character and character:FindFirstChild("HumanoidRootPart")
    if root then
        root.Anchored = false
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
    end
    if humanoid then
        state.recoverRagdollState(character,humanoid)
        humanoid.HipHeight = originalHipHeight
    end
    recoveryBtn.Text = character and character:FindFirstChild("Ragdoll") and "Recovery requested" or "Recovered"
    task.delay(1.2, function() if recoveryBtn.Parent then recoveryBtn.Text = "Recover Character" end end)
end
recoveryBtn.MouseButton1Click:Connect(state.recoverCharacter)
do
    local _,_,setRecoveryLoop=createToggle("Character Recovery Loop",nextOrder(),false,function(on)
        state.characterRecoveryLoopEnabled=on
        -- The guarded loop handles recovery without interrupting normal flight.
    end)
    state.setCharacterRecoveryLoop=setRecoveryLoop
end
task.spawn(function()
    while screenGui.Parent do
        if state.characterRecoveryLoopEnabled then
            local character=LocalPlayer.Character
            local humanoid=character and character:FindFirstChildOfClass("Humanoid")
            local root=character and character:FindFirstChild("HumanoidRootPart")
            local torso=character and (character:FindFirstChild("UpperTorso") or character:FindFirstChild("Torso"))
            local carpetFlying=torso and torso:FindFirstChild("FlightHold") and torso:FindFirstChild("FlightPower")
            local intentionalPhysics=carpetFlying or state.flyEnabled or state.loopGotoEnabled
            if root and not intentionalPhysics then
                if root.Anchored then root.Anchored=false end
                if root.AssemblyAngularVelocity.Magnitude>8 then root.AssemblyAngularVelocity=Vector3.zero end
                if root.AssemblyLinearVelocity.Magnitude>300 then root.AssemblyLinearVelocity=Vector3.zero end
            end
            if humanoid then
                local current=humanoid:GetState()
                local taserLocked=not humanoid:GetStateEnabled(Enum.HumanoidStateType.Running)
                    or not humanoid:GetStateEnabled(Enum.HumanoidStateType.Jumping)
                if character:FindFirstChild("Ragdoll") or taserLocked or (not intentionalPhysics and (humanoid.PlatformStand
                    or current==Enum.HumanoidStateType.FallingDown
                    or current==Enum.HumanoidStateType.Ragdoll
                    or current==Enum.HumanoidStateType.Physics)) then
                    state.recoverRagdollState(character,humanoid)
                end
            end
        end
        task.wait(state.characterRecoveryLoopEnabled and 0.35 or 1)
    end
end)

-- ============================================================
-- V4 GENERAL TOOLKIT
-- ============================================================
-- Keep the large optional toolkit in its own function scope. Many executor
-- compilers retain Lua's per-function local/register limit; putting every UI
-- control in the root chunk makes loadstring return nil before Lucid starts.
local function initializeV4Toolkit()
local AvatarEditorService=game:GetService("AvatarEditorService")
local shortcutKeys = { Migraine=Enum.KeyCode.F8 }
local shortcutBoxes = {}
local setPhotoModeToggle
local function actionButton(textValue, callback, color)
    local row = rowFrame(nextOrder(), 32)
    local compactWidth=math.min(260,math.max(64,52+#textValue*6.6))
    local button = create("TextButton", {
        Size = UDim2.new(0, compactWidth, 0, 28), Position=UDim2.new(0.5,-compactWidth/2,0,0),
        BackgroundColor3 = color or Color3.fromRGB(62, 52, 92),
        BorderSizePixel = 0, Text = textValue, TextColor3 = Color3.fromRGB(235, 230, 245),
        TextSize = 12, Font = Enum.Font.GothamSemibold, Parent = row,
    })
    local function resizeForCurrentText()
        local width=math.min(260,math.max(64,52+#button.Text*6.6))
        pcall(function()
            width=math.min(260,math.max(64,52+game:GetService("TextService"):GetTextSize(
                button.Text,button.TextSize,button.Font,Vector2.new(1000,28)).X))
        end)
        local rowWidth=math.floor(row.AbsoluteSize.X/panelLayoutScale(row))
        if rowWidth>0 then width=math.min(width,rowWidth) end
        button.Size=UDim2.new(0,width,0,28); button.Position=UDim2.new(0.5,-width/2,0,0)
    end
    resizeForCurrentText()
    track(button:GetPropertyChangedSignal("Text"):Connect(resizeForCurrentText))
    track(row:GetPropertyChangedSignal("AbsoluteSize"):Connect(resizeForCurrentText))
    create("UICorner", { CornerRadius = UDim.new(0, 6), Parent = button })
    local function runAction() callback(button) end
    button.MouseButton1Click:Connect(runAction)
    registerFavorite(textValue, runAction, button)
    state.commandActions=state.commandActions or {}
    state.commandActions[textValue]=runAction
    return button
end

useCategory("Hitbox Extender")
do
    local hitboxHeading=sectionLabel("Player Limb Extender",nextOrder())
    state.openHitboxOptions=function()
        mainFrame.Visible=true
        minimized=false; content.Visible=true; mainResizeHandle.Visible=true
        mainFrame.Size=mainExpandedSize; minimizeBtn.Text="-"
        searchBox.Text=""; state.mainNavigation.select("Player")
        local meta=categoryMeta["Hitbox Extender"]
        meta.setOpen(true)
        local scroll=content
        if meta.body.Parent~=meta.wrapper then
            meta.revealDock(); scroll=meta.body.Parent
        end
        task.defer(function()
            if not hitboxHeading.Parent or not scroll.Parent then return end
            local offset=hitboxHeading.AbsolutePosition.Y-scroll.AbsolutePosition.Y+scroll.CanvasPosition.Y-6
            scroll.CanvasPosition=Vector2.new(0,math.max(0,offset))
        end)
        if state.refreshLucidDock then state.refreshLucidDock() end
    end
    local selectedName=nil
    local syncing=false
    local updatingName=false
    local suggestionGeneration=0
    local setExtenderToggle=nil
    local playerRow=rowFrame(nextOrder(),30)
    local playerBox=styledBox(playerRow,{Size=UDim2.new(1,-74,0,26),
        Position=UDim2.new(0,0,0.5,-13),Text="",PlaceholderText="Select / type username"})
    local addButton=create("TextButton",{Size=UDim2.new(0,30,0,26),Position=UDim2.new(1,-68,0.5,-13),
        BackgroundColor3=Color3.fromRGB(62,92,72),BorderSizePixel=0,Text="+",
        TextColor3=Color3.fromRGB(235,245,235),TextSize=18,Font=Enum.Font.GothamBold,Parent=playerRow})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=addButton})
    local dropdown=create("TextButton",{Size=UDim2.new(0,32,0,26),Position=UDim2.new(1,-32,0.5,-13),
        BackgroundColor3=Color3.fromRGB(62,52,92),BorderSizePixel=0,Text="▼",
        TextColor3=Color3.fromRGB(235,230,245),TextSize=12,Font=Enum.Font.Gotham,Parent=playerRow})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=dropdown})
    local excludeRow=rowFrame(nextOrder(),30)
    local excludeBox=styledBox(excludeRow,{Size=UDim2.new(1,-74,0,26),
        Position=UDim2.new(0,0,0.5,-13),Text="",PlaceholderText="Exclude from All: username"})
    local excludeButton=create("TextButton",{Size=UDim2.new(0,30,0,26),Position=UDim2.new(1,-68,0.5,-13),
        BackgroundColor3=Color3.fromRGB(92,62,72),BorderSizePixel=0,Text="+",
        TextColor3=Color3.fromRGB(245,225,230),TextSize=18,Font=Enum.Font.GothamBold,Parent=excludeRow})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=excludeButton})
    local excludeDropdown=create("TextButton",{Size=UDim2.new(0,32,0,26),Position=UDim2.new(1,-32,0.5,-13),
        BackgroundColor3=Color3.fromRGB(62,52,92),BorderSizePixel=0,Text="▼",
        TextColor3=Color3.fromRGB(235,230,245),TextSize=12,Font=Enum.Font.Gotham,Parent=excludeRow})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=excludeDropdown})
    local menuDestination="target"
    local menuRow=rowFrame(nextOrder(),0)
    local menu=create("ScrollingFrame",{Size=UDim2.new(1,0,0,110),BackgroundColor3=Color3.fromRGB(35,32,45),
        BorderSizePixel=0,ScrollBarThickness=4,CanvasSize=UDim2.new(),Visible=false,Parent=menuRow})
    local statusRow=rowFrame(nextOrder(),26)
    local targetStatus=create("TextLabel",{Size=UDim2.fromScale(1,1),BackgroundTransparency=1,
        Text="Add names with + / Enter; selection works while off",TextWrapped=true,
        TextColor3=Color3.fromRGB(180,175,195),TextSize=10,Font=Enum.Font.Gotham,
        TextXAlignment=Enum.TextXAlignment.Left,Parent=statusRow})
    local function closeMenu() menu.Visible=false; menuRow.Size=UDim2.new(1,0,0,0) end
    local function setPlayerText(text)
        updatingName=true; playerBox.Text=text; updatingName=false
    end
    local function selectPlayer(name,destination)
        local player=Players:FindFirstChild(name)
        if not player or player==LocalPlayer then
            selectedName=nil; targetStatus.Text="Player left — select another player"; return false
        end
        suggestionGeneration+=1
        if destination=="exclude" then
            updatingName=true; excludeBox.Text=player.Name; updatingName=false; closeMenu()
            targetStatus.Text="Ready to exclude from All: @"..player.Name
            return true
        end
        selectedName=player.Name; setPlayerText(player.Name); closeMenu()
        targetStatus.Text="Ready to add: @"..player.Name
        return true
    end
    local function addPlayer()
        local ok,message=state.hitboxApi.addTarget(playerBox.Text)
        if ok then
            selectedName=nil; suggestionGeneration+=1; setPlayerText(""); closeMenu()
        else targetStatus.Text=message end
    end
    addButton.MouseButton1Click:Connect(addPlayer)
    local function excludePlayer()
        local ok,message=state.hitboxApi.addExcluded(excludeBox.Text)
        if ok then
            suggestionGeneration+=1; updatingName=true; excludeBox.Text=""; updatingName=false; closeMenu()
        else targetStatus.Text=message end
    end
    excludeButton.MouseButton1Click:Connect(excludePlayer)
    local function showSuggestions(input,excludedPlayer,destination)
        destination=destination or "target"; menuDestination=destination
        for _,item in ipairs(menu:GetChildren()) do item:Destroy() end
        local query=tostring(input or ""):match("^%s*(.-)%s*$"):gsub("^@",""):lower()
        local players=Players:GetPlayers()
        table.sort(players,function(a,b) return a.Name:lower()<b.Name:lower() end)
        local count=0
        for _,player in ipairs(players) do
            if player~=LocalPlayer and player~=excludedPlayer and (query==""
                or player.Name:lower():find(query,1,true) or player.DisplayName:lower():find(query,1,true)) then
                local choice=create("TextButton",{Size=UDim2.new(1,-6,0,25),Position=UDim2.new(0,0,0,count*25),
                    BackgroundTransparency=1,Text=player.DisplayName.." (@"..player.Name..")",
                    TextColor3=Color3.fromRGB(225,220,240),TextSize=11,Font=Enum.Font.Gotham,
                    TextTruncate=Enum.TextTruncate.AtEnd,Parent=menu})
                choice.MouseButton1Click:Connect(function() selectPlayer(player.Name,destination) end)
                count+=1
            end
        end
        if count==0 then closeMenu(); return end
        menu.CanvasSize=UDim2.new(0,0,0,count*25); menu.CanvasPosition=Vector2.zero
        menu.Visible=true; menuRow.Size=UDim2.new(1,0,0,114)
    end
    dropdown.MouseButton1Click:Connect(function()
        suggestionGeneration+=1
        if menu.Visible and menuDestination=="target" then closeMenu() else showSuggestions("") end
    end)
    excludeDropdown.MouseButton1Click:Connect(function()
        suggestionGeneration+=1
        if menu.Visible and menuDestination=="exclude" then closeMenu() else showSuggestions("",nil,"exclude") end
    end)
    track(playerBox:GetPropertyChangedSignal("Text"):Connect(function()
        if updatingName or not playerBox:IsFocused() then return end
        selectedName=nil
        suggestionGeneration+=1
        local generation=suggestionGeneration
        task.delay(0.15,function()
            if generation==suggestionGeneration and playerBox.Parent and playerBox:IsFocused() then
                showSuggestions(playerBox.Text)
            end
        end)
    end))
    playerBox.FocusLost:Connect(function(enterPressed,input)
        suggestionGeneration+=1
        -- Let a clicked suggestion win; completing on mouse-down would hide
        -- the list before that button receives its mouse-up/click event.
        if not enterPressed and menu.Visible and menuDestination=="target" and input and (input.UserInputType==Enum.UserInputType.MouseButton1
            or input.UserInputType==Enum.UserInputType.Touch) then
            local pointer=input.UserInputType==Enum.UserInputType.Touch and input.Position
                or UserInputService:GetMouseLocation()
            local position,size=menu.AbsolutePosition,menu.AbsoluteSize
            if pointer.X>=position.X and pointer.X<=position.X+size.X
                and pointer.Y>=position.Y and pointer.Y<=position.Y+size.Y then return end
        end
        local player,message=state.hitboxApi.resolvePlayer(playerBox.Text)
        if player then
            selectPlayer(player.Name)
            if enterPressed then addPlayer() end
        else selectedName=nil; targetStatus.Text=message end
    end)
    track(excludeBox:GetPropertyChangedSignal("Text"):Connect(function()
        if updatingName or not excludeBox:IsFocused() then return end
        suggestionGeneration+=1
        local generation=suggestionGeneration
        task.delay(0.15,function()
            if generation==suggestionGeneration and excludeBox.Parent and excludeBox:IsFocused() then
                showSuggestions(excludeBox.Text,nil,"exclude")
            end
        end)
    end))
    excludeBox.FocusLost:Connect(function(enterPressed,input)
        suggestionGeneration+=1
        if not enterPressed and menu.Visible and menuDestination=="exclude" and input
            and (input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch) then
            local pointer=input.UserInputType==Enum.UserInputType.Touch and input.Position or UserInputService:GetMouseLocation()
            local position,size=menu.AbsolutePosition,menu.AbsoluteSize
            if pointer.X>=position.X and pointer.X<=position.X+size.X
                and pointer.Y>=position.Y and pointer.Y<=position.Y+size.Y then return end
        end
        local query=excludeBox.Text:match("^%s*(.-)%s*$")
        if query=="" then return end
        local player,message=state.hitboxApi.resolvePlayer(query)
        if player then
            selectPlayer(player.Name,"exclude")
            if enterPressed then excludePlayer() end
        else targetStatus.Text=message end
    end)
    local rosterOpen=false
    local rosterRow=rowFrame(nextOrder(),26)
    local rosterButton=create("TextButton",{Size=UDim2.new(1,-56,0,24),BackgroundColor3=Color3.fromRGB(38,34,50),
        BorderSizePixel=0,Text=">  Selected Players (0)",TextColor3=Color3.fromRGB(210,190,245),
        TextSize=10,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,Parent=rosterRow})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=rosterButton})
    create("UIPadding",{PaddingLeft=UDim.new(0,8),Parent=rosterButton})
    local clearButton=create("TextButton",{Size=UDim2.new(0,50,0,24),Position=UDim2.new(1,-50,0,0),
        BackgroundColor3=Color3.fromRGB(92,42,52),BorderSizePixel=0,Text="Clear",
        TextColor3=Color3.fromRGB(245,225,230),TextSize=10,Font=Enum.Font.Gotham,Parent=rosterRow})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=clearButton})
    local rosterContainer=rowFrame(nextOrder(),0)
    local roster=create("ScrollingFrame",{Size=UDim2.fromScale(1,1),BackgroundTransparency=1,
        BorderSizePixel=0,ScrollBarThickness=3,CanvasSize=UDim2.new(),Visible=false,Parent=rosterContainer})
    local function refreshRoster()
        local names=state.hitboxApi.getNames()
        rosterButton.Text=(rosterOpen and "v  " or ">  ").."Selected Players ("..#names..")"
        for _,child in ipairs(roster:GetChildren()) do child:Destroy() end
        roster.Visible=rosterOpen
        rosterContainer.Size=UDim2.new(1,0,0,rosterOpen and math.min(150,math.max(25,#names*25)) or 0)
        if not rosterOpen then return end
        roster.CanvasSize=UDim2.new(0,0,0,math.max(25,#names*25))
        if #names==0 then
            create("TextLabel",{Size=UDim2.new(1,0,0,24),BackgroundTransparency=1,Text="No selected players",
                TextColor3=Color3.fromRGB(180,175,195),TextSize=10,Font=Enum.Font.Gotham,Parent=roster})
        end
        for index,name in ipairs(names) do
            local row=create("Frame",{Size=UDim2.new(1,-4,0,24),Position=UDim2.new(0,0,0,(index-1)*25),
                BackgroundColor3=Color3.fromRGB(30,28,38),BorderSizePixel=0,Parent=roster})
            create("UICorner",{CornerRadius=UDim.new(0,5),Parent=row})
            create("TextLabel",{Size=UDim2.new(1,-36,1,0),Position=UDim2.new(0,8,0,0),BackgroundTransparency=1,
                Text="• "..name,TextColor3=Color3.fromRGB(210,190,245),TextSize=10,Font=Enum.Font.Gotham,
                TextXAlignment=Enum.TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd,Parent=row})
            local remove=create("TextButton",{Size=UDim2.new(0,26,0,20),Position=UDim2.new(1,-28,0.5,-10),
                BackgroundColor3=Color3.fromRGB(92,42,52),BorderSizePixel=0,Text="-",
                TextColor3=Color3.fromRGB(245,225,230),TextSize=15,Font=Enum.Font.GothamBold,Parent=row})
            create("UICorner",{CornerRadius=UDim.new(0,5),Parent=remove})
            remove.MouseButton1Click:Connect(function() state.hitboxApi.removeTarget(name) end)
        end
    end
    rosterButton.MouseButton1Click:Connect(function() rosterOpen=not rosterOpen; refreshRoster() end)
    clearButton.MouseButton1Click:Connect(function()
        selectedName=nil; suggestionGeneration+=1; setPlayerText(""); closeMenu()
        state.hitboxApi.clearTargets()
    end)
    local function initializeExclusionRoster()
        local open=false
        local header=rowFrame(nextOrder(),26)
        local expand=create("TextButton",{Size=UDim2.new(1,-56,0,24),BackgroundColor3=Color3.fromRGB(38,34,50),
            BorderSizePixel=0,Text=">  Excluded from All (0)",TextColor3=Color3.fromRGB(235,190,205),
            TextSize=10,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,Parent=header})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=expand})
        create("UIPadding",{PaddingLeft=UDim.new(0,8),Parent=expand})
        local clear=create("TextButton",{Size=UDim2.new(0,50,0,24),Position=UDim2.new(1,-50,0,0),
            BackgroundColor3=Color3.fromRGB(92,42,52),BorderSizePixel=0,Text="Clear",
            TextColor3=Color3.fromRGB(245,225,230),TextSize=10,Font=Enum.Font.Gotham,Parent=header})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=clear})
        local container=rowFrame(nextOrder(),0)
        local list=create("ScrollingFrame",{Size=UDim2.fromScale(1,1),BackgroundTransparency=1,
            BorderSizePixel=0,ScrollBarThickness=3,CanvasSize=UDim2.new(),Visible=false,Parent=container})
        local function refresh()
            local names=state.hitboxApi.getExcludedNames()
            expand.Text=(open and "v  " or ">  ").."Excluded from All ("..#names..")"
            for _,child in ipairs(list:GetChildren()) do child:Destroy() end
            list.Visible=open
            local height=math.max(25,math.ceil(#names/3)*25)
            container.Size=UDim2.new(1,0,0,open and math.min(150,height) or 0)
            if not open then return end
            list.CanvasSize=UDim2.new(0,0,0,height)
            if #names==0 then
                create("TextLabel",{Size=UDim2.new(1,0,0,24),BackgroundTransparency=1,Text="No exclusions",
                    TextColor3=Color3.fromRGB(180,175,195),TextSize=10,Font=Enum.Font.Gotham,Parent=list})
            end
            for index,name in ipairs(names) do
                local row=create("Frame",{Size=UDim2.new(1/3,-4,0,24),
                    Position=UDim2.new(((index-1)%3)/3,0,0,math.floor((index-1)/3)*25),
                    BackgroundColor3=Color3.fromRGB(30,28,38),BorderSizePixel=0,Parent=list})
                create("UICorner",{CornerRadius=UDim.new(0,5),Parent=row})
                create("TextLabel",{Size=UDim2.new(1,-28,1,0),Position=UDim2.new(0,5,0,0),BackgroundTransparency=1,
                    Text=name,TextColor3=Color3.fromRGB(235,190,205),TextSize=10,Font=Enum.Font.Gotham,
                    TextXAlignment=Enum.TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd,Parent=row})
                local remove=create("TextButton",{Size=UDim2.new(0,18,0,20),Position=UDim2.new(1,-20,0.5,-10),
                    BackgroundColor3=Color3.fromRGB(92,42,52),BorderSizePixel=0,Text="-",
                    TextColor3=Color3.fromRGB(245,225,230),TextSize=15,Font=Enum.Font.GothamBold,Parent=row})
                create("UICorner",{CornerRadius=UDim.new(0,5),Parent=remove})
                remove.MouseButton1Click:Connect(function() state.hitboxApi.removeExcluded(name) end)
            end
        end
        expand.MouseButton1Click:Connect(function() open=not open; refresh() end)
        clear.MouseButton1Click:Connect(function()
            suggestionGeneration+=1; updatingName=true; excludeBox.Text=""; updatingName=false; closeMenu()
            state.hitboxApi.clearExcluded()
        end)
        return refresh
    end
    local refreshExclusionRoster=initializeExclusionRoster()
    local _,_,setAllPlayersToggle=createToggle("Extend All Players",nextOrder(),false,function(on)
        if not syncing then state.hitboxApi.setAll(on) end
    end)
    local sizeRow=rowFrame(nextOrder(),30)
    create("TextLabel",{Size=UDim2.new(1,-85,1,0),BackgroundTransparency=1,Text="Size (1–1000 studs)",
        TextColor3=Color3.fromRGB(210,210,220),TextSize=12,Font=Enum.Font.Gotham,
        TextXAlignment=Enum.TextXAlignment.Left,Parent=sizeRow})
    local sizeBox=styledBox(sizeRow,{Size=UDim2.new(0,75,0,26),Position=UDim2.new(1,-75,0.5,-13),
        Text=tostring(state.hitboxSizeValue)})
    sizeBox.FocusLost:Connect(function()
        local size=tonumber(sizeBox.Text)
        if size and size==size and size>=1 and size<=1000 then state.hitboxSizeValue=size end
        sizeBox.Text=tostring(state.hitboxSizeValue); state.hitboxApi.update()
    end)
    local partSetters={}
    for _,definition in ipairs({{"Extend Head","hitboxHeadEnabled",false},
        {"Extend Torso (R6 / R15)","hitboxTorsoEnabled",false},
        {"Extend HumanoidRootPart","hitboxRootEnabled",true}}) do
        local key=definition[2]
        local _,_,setPart=createToggle(definition[1],nextOrder(),definition[3],function(on)
            if not syncing then state[key]=on; state.hitboxApi.update() end
        end)
        partSetters[key]=setPart
    end
    local allPartsRow=rowFrame(nextOrder(),28)
    local allPartsButton=create("TextButton",{Size=UDim2.new(0,96,0,24),Position=UDim2.new(0.5,-48,0,0),
        BackgroundColor3=Color3.fromRGB(62,52,92),BorderSizePixel=0,Text="All Parts",
        TextColor3=Color3.fromRGB(235,230,245),TextSize=11,Font=Enum.Font.Gotham,Parent=allPartsRow})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=allPartsButton})
    allPartsButton.MouseButton1Click:Connect(function()
        for _,setPart in pairs(partSetters) do setPart(true,true) end
    end)
    createToggle("Limb Proximity Shrink",nextOrder(),true,function(on)
        state.hitboxShrinkEnabled=on; state.hitboxApi.update()
    end)
    local _,_,setter=createToggle("Extend Selected Player Limb",nextOrder(),false,function(on)
        if syncing then return end
        if on then
            -- Pending text is validated before adding; an empty field uses
            -- the named list. All Players deliberately ignores pending text.
            local query=playerBox.Text:match("^%s*(.-)%s*$")
            local ok,message
            if not state.hitboxApi.getAll() and query~="" then
                local player
                player,message=state.hitboxApi.resolvePlayer(query)
                if player then ok,message=state.hitboxApi.enable(player.Name) end
            else ok,message=state.hitboxApi.enable("") end
            if not ok then
                targetStatus.Text=message
                notifyLucid("Limb Extender",message,Color3.fromRGB(230,90,105))
                syncing=true; setExtenderToggle(false,true); syncing=false
            else selectedName=nil; setPlayerText(""); closeMenu()
            end
        else state.hitboxApi.disable() end
    end)
    setExtenderToggle=setter
    state.refreshHitboxUi=function()
        syncing=true
        local enabled=state.hitboxApi.isEnabled()
        if activeFeatures["Extend Selected Player Limb"]~=enabled then setter(enabled,true) end
        local all=state.hitboxApi.getAll()
        if activeFeatures["Extend All Players"]~=all then setAllPlayersToggle(all,true) end
        local count=state.hitboxApi.getTargetCount()
        targetStatus.Text=(enabled and "Extending: " or "Ready (off): ")
            ..(all and "All players" or "Selected list").." ("..count..")"
        if all then targetStatus.Text..=" — exclusions applied; named list ignored" end
        if not state.hitboxHeadEnabled and not state.hitboxTorsoEnabled and not state.hitboxRootEnabled then
            targetStatus.Text="Choose at least one part to extend"
        end
        if not sizeBox:IsFocused() then sizeBox.Text=tostring(state.hitboxSizeValue) end
        refreshRoster()
        refreshExclusionRoster()
        syncing=false
    end
    track(Players.PlayerRemoving:Connect(function(player)
        if player.Name==selectedName then
            selectedName=nil; suggestionGeneration+=1
            setPlayerText(""); targetStatus.Text="Player left — add another player"
        end
        if menu.Visible then
            showSuggestions(menuDestination=="exclude" and excludeBox.Text or playerBox.Text,player,menuDestination)
        end
    end))
    track(Players.PlayerAdded:Connect(function()
        if menu.Visible then
            showSuggestions(menuDestination=="exclude" and excludeBox.Text or playerBox.Text,nil,menuDestination)
        end
    end))
    local creditRow=rowFrame(nextOrder(),45)
    create("TextLabel",{Size=UDim2.fromScale(1,1),BackgroundTransparency=1,
        Text="Concept credit: AAPVdev / AXIOS LimbExtender\nLocal-only adaptation • server hits not guaranteed",
        TextWrapped=true,TextColor3=Color3.fromRGB(160,150,185),TextSize=10,
        Font=Enum.Font.Gotham,Parent=creditRow})
    state.refreshHitboxUi()
    addCleanup(function() state.refreshHitboxUi=nil; state.openHitboxOptions=nil end)
end
-- Fly uses camera-relative movement without inserting permanent character parts.
useCategory("Player")
sectionLabel("Movement+", nextOrder())
local flySpeedRow = rowFrame(nextOrder())
create("TextLabel", { Size = UDim2.new(1, -78, 1, 0), BackgroundTransparency = 1,
    Text = "Fly speed", TextColor3 = Color3.fromRGB(210,210,220), TextSize = 13,
    Font = Enum.Font.Gotham, TextXAlignment = Enum.TextXAlignment.Left, Parent = flySpeedRow })
local flySpeedBox = styledBox(flySpeedRow, { Size = UDim2.new(0,70,0,24), Position = UDim2.new(1,-70,0.5,-12), Text = "50" })
flySpeedBox.FocusLost:Connect(function()
    state.flySpeed = math.clamp(tonumber(flySpeedBox.Text) or state.flySpeed, 1, 500)
    flySpeedBox.Text = tostring(state.flySpeed)
end)
local _, fireFly, setFly = createToggle("Fly", nextOrder(), false, function(on)
    state.flyEnabled = on
    local h = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
    if h and not on then h.PlatformStand = false end
end)
sectionLabel("Player Utilities", nextOrder())
do
    -- Own only the current local Head. Never retain enforcement on an old
    -- character, a preview clone, or a part transferred to another player.
    local character,head,originalTransparency=nil,nil,nil
    local headChanged,headAncestry,childAdded,childRemoved=nil,nil,nil,nil
    local function isOwnHead(part,owner)
        return owner~=nil and owner==LocalPlayer.Character and Players:GetPlayerFromCharacter(owner)==LocalPlayer
            and part~=nil and part:IsA("BasePart") and part.Name=="Head" and part.Parent==owner
            and owner:FindFirstChild("Head")==part
    end
    local function releaseHead()
        if headChanged then headChanged:Disconnect(); headChanged=nil end
        if headAncestry then headAncestry:Disconnect(); headAncestry=nil end
        local previous,transparency=head,originalTransparency
        head=nil; originalTransparency=nil
        if previous and previous.Parent and transparency~=nil then
            -- Restore only the part this feature actually changed, even if it
            -- was moved. Do not reset other players' visibility globally.
            pcall(function() previous.LocalTransparencyModifier=transparency end)
        end
    end
    local function releaseCharacter()
        if childAdded then childAdded:Disconnect(); childAdded=nil end
        if childRemoved then childRemoved:Disconnect(); childRemoved=nil end
        releaseHead(); character=nil
    end
    local function bindHead(part)
        if not state.localHeadlessEnabled or not isOwnHead(part,character) then return end
        if head==part then return end
        releaseHead(); head=part; originalTransparency=part.LocalTransparencyModifier
        local owner=character
        local function enforce()
            if head~=part then return end
            if not state.localHeadlessEnabled or not isOwnHead(part,owner) then
                releaseHead(); return
            end
            if part.LocalTransparencyModifier~=1 then part.LocalTransparencyModifier=1 end
        end
        headChanged=part:GetPropertyChangedSignal("LocalTransparencyModifier"):Connect(enforce)
        headAncestry=part.AncestryChanged:Connect(enforce)
        enforce()
    end
    local function bindCharacter(owner)
        releaseCharacter()
        if not state.localHeadlessEnabled or owner~=LocalPlayer.Character
            or not owner or Players:GetPlayerFromCharacter(owner)~=LocalPlayer then return end
        character=owner
        childAdded=owner.ChildAdded:Connect(function(part)
            if character==owner and part.Name=="Head" then bindHead(part) end
        end)
        childRemoved=owner.ChildRemoved:Connect(function(part)
            if character==owner and part==head then releaseHead() end
        end)
        bindHead(owner:FindFirstChild("Head"))
    end
    createToggle("Local Headless",nextOrder(),false,function(on)
        state.localHeadlessEnabled=on
        bindCharacter(LocalPlayer.Character)
    end)
    track(LocalPlayer.CharacterAdded:Connect(bindCharacter))
    track(LocalPlayer.CharacterRemoving:Connect(function(owner)
        if character==owner then releaseCharacter() end
    end))
    addCleanup(function() state.localHeadlessEnabled=false; releaseCharacter() end)
end

do
local spectatingPlayer = nil
local spectateWindow=create("Frame",{Name="LucidSpectatePreview",Size=UDim2.new(0,300,0,260),
    Position=UDim2.new(0.5,180,0.5,-130),BackgroundColor3=Color3.fromRGB(18,18,24),
    BackgroundTransparency=0.05,BorderSizePixel=0,Active=true,Draggable=true,Visible=false,ZIndex=155,Parent=screenGui})
create("UICorner",{CornerRadius=UDim.new(0,9),Parent=spectateWindow})
create("UIStroke",{Color=Color3.fromRGB(105,80,170),Thickness=1.2,Transparency=0.15,Parent=spectateWindow})
local spectateTitle=create("TextLabel",{Size=UDim2.new(1,-160,0,32),Position=UDim2.new(0,10,0,0),
    BackgroundTransparency=1,Text="Spectate Preview",TextColor3=Color3.fromRGB(225,215,245),TextSize=12,
    Font=Enum.Font.GothamBold,TextXAlignment=Enum.TextXAlignment.Left,
    TextTruncate=Enum.TextTruncate.AtEnd,ZIndex=156,Parent=spectateWindow})
local spectatePin=false
local spectateFullButton=create("TextButton",{Size=UDim2.new(0,46,0,24),Position=UDim2.new(1,-151,0,4),
    BackgroundColor3=Color3.fromRGB(52,48,67),BorderSizePixel=0,Text="Full",
    TextColor3=Color3.fromRGB(220,215,230),TextSize=9,Font=Enum.Font.GothamSemibold,
    ZIndex=157,Parent=spectateWindow})
local spectatePinButton=create("TextButton",{Size=UDim2.new(0,30,0,24),Position=UDim2.new(1,-100,0,4),
    BackgroundColor3=Color3.fromRGB(52,48,67),BorderSizePixel=0,Text="Pin",TextColor3=Color3.fromRGB(220,215,230),
    TextSize=9,Font=Enum.Font.GothamSemibold,ZIndex=157,Parent=spectateWindow})
local spectateMinButton=create("TextButton",{Size=UDim2.new(0,26,0,24),Position=UDim2.new(1,-64,0,4),
    BackgroundColor3=Color3.fromRGB(52,48,67),BorderSizePixel=0,Text="-",TextColor3=Color3.fromRGB(220,215,230),
    TextSize=12,Font=Enum.Font.GothamBold,ZIndex=157,Parent=spectateWindow})
local spectateCloseButton=create("TextButton",{Size=UDim2.new(0,26,0,24),Position=UDim2.new(1,-32,0,4),
    BackgroundColor3=Color3.fromRGB(105,48,62),BorderSizePixel=0,Text="X",TextColor3=Color3.fromRGB(245,225,230),
    TextSize=10,Font=Enum.Font.GothamBold,ZIndex=157,Parent=spectateWindow})
for _,button in ipairs({spectateFullButton,spectatePinButton,spectateMinButton,spectateCloseButton}) do
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=button})
end
local spectateControls=create("Frame",{Size=UDim2.new(1,-12,0,25),Position=UDim2.fromOffset(6,34),
    BackgroundTransparency=1,ZIndex=156,Parent=spectateWindow})
local spectateFollowButton=create("TextButton",{Size=UDim2.fromOffset(64,24),
    BackgroundColor3=Color3.fromRGB(62,105,80),BorderSizePixel=0,Text="Follow",
    TextColor3=Color3.fromRGB(220,215,230),TextSize=10,Font=Enum.Font.GothamSemibold,
    ZIndex=157,Parent=spectateControls})
create("UICorner",{CornerRadius=UDim.new(0,5),Parent=spectateFollowButton})
create("TextLabel",{Size=UDim2.new(1,-70,1,0),Position=UDim2.fromOffset(70,0),
    BackgroundTransparency=1,Text="RMB: orbit  •  Wheel: zoom",TextColor3=Color3.fromRGB(180,170,200),
    TextSize=9,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,
    TextTruncate=Enum.TextTruncate.AtEnd,ZIndex=156,Parent=spectateControls})
local spectateViewport=create("ViewportFrame",{Size=UDim2.new(1,-12,1,-70),Position=UDim2.new(0,6,0,64),
    BackgroundColor3=Color3.fromRGB(32,34,42),BackgroundTransparency=0.05,BorderSizePixel=0,
    Ambient=Color3.fromRGB(185,185,195),LightColor=Color3.fromRGB(235,235,240),LightDirection=Vector3.new(-1,-1,-1),
    Active=true,ZIndex=156,Parent=spectateWindow})
create("UICorner",{CornerRadius=UDim.new(0,6),Parent=spectateViewport})
local spectateWorld=Instance.new("WorldModel"); spectateWorld.Parent=spectateViewport
local spectateCamera=Instance.new("Camera"); spectateCamera.FieldOfView=55; spectateCamera.Parent=spectateViewport
spectateViewport.CurrentCamera=spectateCamera
local spectateClone=nil
local spectateSourceCharacter=nil
local spectatePartPairs={}
local spectateBackground={}
local spectateBackgroundCenter=nil
local spectateBackgroundAt=0
local spectateCharacterConnections={}
local spectateCloneDirty=false
local spectateCloneAt=0
local function disconnectSpectateCharacter()
    for _,connection in ipairs(spectateCharacterConnections) do connection:Disconnect() end
    table.clear(spectateCharacterConnections)
end
local function descendantKey(object,root)
    local pieces={}
    while object and object~=root do
        local index=0
        for _,sibling in ipairs(object.Parent:GetChildren()) do
            if sibling.Name==object.Name and sibling.ClassName==object.ClassName then
                index+=1
                if sibling==object then break end
            end
        end
        table.insert(pieces,1,object.Name..":"..object.ClassName..":"..index)
        object=object.Parent
    end
    return table.concat(pieces,"/")
end
local function rebuildSpectateClone(character)
    disconnectSpectateCharacter()
    if spectateClone then spectateClone:Destroy(); spectateClone=nil end
    table.clear(spectatePartPairs); spectateSourceCharacter=character
    spectateCloneDirty=false; spectateCloneAt=os.clock()
    if not character then return end
    local function markAppearanceDirty(object)
        if not object:FindFirstAncestorWhichIsA("Tool") and (object:IsA("BasePart")
            or object:IsA("Accessory") or object:IsA("Clothing") or object:IsA("BodyColors")
            or object:IsA("Decal") or object:IsA("SurfaceAppearance")) then
            spectateCloneDirty=true
        end
    end
    table.insert(spectateCharacterConnections,character.DescendantAdded:Connect(markAppearanceDirty))
    table.insert(spectateCharacterConnections,character.DescendantRemoving:Connect(markAppearanceDirty))
    local wasArchivable=character.Archivable; character.Archivable=true
    local ok,clone=pcall(function() return character:Clone() end)
    character.Archivable=wasArchivable
    if not ok or not clone then return end
    clone.Name="SpectateClone"
    for _,object in ipairs(clone:GetDescendants()) do
        if object:IsA("Script") or object:IsA("LocalScript") or object:IsA("Tool") then object:Destroy()
        elseif object:IsA("BasePart") then
            object.Anchored=true; object.CanCollide=false; object.CanTouch=false; object.CanQuery=false
            object.CastShadow=false; object.LocalTransparencyModifier=0
        elseif object:IsA("Humanoid") then
            object.DisplayDistanceType=Enum.HumanoidDisplayDistanceType.None
        end
    end
    local cloneParts={}
    for _,object in ipairs(clone:GetDescendants()) do
        if object:IsA("BasePart") then cloneParts[descendantKey(object,clone)]=object end
    end
    for _,object in ipairs(character:GetDescendants()) do
        if object:IsA("BasePart") then
            local clonePart=cloneParts[descendantKey(object,character)]
            if clonePart then table.insert(spectatePartPairs,{object,clonePart}) end
        end
    end
    spectateClone=clone; clone.Parent=spectateWorld
end
local function refreshSpectateBackground(center,character)
    if spectateBackgroundCenter and (center-spectateBackgroundCenter).Magnitude<30
        and os.clock()-spectateBackgroundAt<3 then return end
    spectateBackgroundCenter=center; spectateBackgroundAt=os.clock()
    for _,clone in ipairs(spectateBackground) do clone:Destroy() end
    table.clear(spectateBackground)
    local params=OverlapParams.new()
    params.MaxParts=120
    params.FilterType=Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances={character}
    local ok,parts=pcall(function() return workspace:GetPartBoundsInRadius(center,85,params) end)
    if not ok then return end
    for _,part in ipairs(parts) do
        if part:IsA("BasePart") and part.Archivable and part.Transparency<1 then
            local cloned,copy=pcall(function() return part:Clone() end)
            if cloned and copy then
                for _,child in ipairs(copy:GetDescendants()) do
                    if child:IsA("Script") or child:IsA("LocalScript") or child:IsA("ClickDetector")
                        or child:IsA("ProximityPrompt") then child:Destroy() end
                end
                copy.Anchored=true; copy.CanCollide=false; copy.CastShadow=false
                copy.Parent=spectateWorld
                table.insert(spectateBackground,copy)
            end
        end
    end
end
local spectateCameraState=nil
local spectateFullScreen=false
local spectateRightMouse=false
local spectateMouseBehavior=nil
local spectateFollow=true
local spectateHeading=0
local spectateYaw=0
local spectatePitch=0.25
local spectateDistance=9
local function updateSpectateHeading(root)
    if root then
        local look=root.CFrame.LookVector
        if look.X*look.X+look.Z*look.Z>0.0001 then spectateHeading=math.atan2(-look.X,-look.Z) end
    end
end
local function setSpectateFollow(on)
    on=on==true
    if on==spectateFollow then return end
    if on then
        spectateYaw=0; spectatePitch=0.25
    else
        local root=spectatingPlayer and spectatingPlayer.Character
            and spectatingPlayer.Character:FindFirstChild("HumanoidRootPart")
        updateSpectateHeading(root)
        spectateYaw=spectateHeading+spectateYaw -- Relative Follow yaw -> fixed world orbit yaw.
    end
    spectateFollow=on
    spectateFollowButton.Text=on and "Follow" or "Orbit"
    spectateFollowButton.BackgroundColor3=on and Color3.fromRGB(62,105,80) or Color3.fromRGB(52,48,67)
end
local function releaseSpectateMouse()
    if spectateRightMouse and spectateMouseBehavior~=nil then
        UserInputService.MouseBehavior=spectateMouseBehavior
    end
    spectateRightMouse=false; spectateMouseBehavior=nil
end
local function setSpectateFullScreen(on)
    releaseSpectateMouse()
    spectateFullScreen=on==true
    spectateFullButton.Text=spectateFullScreen and "Small" or "Full"
    if spectateFullScreen then
        local camera=workspace.CurrentCamera
        if camera and not spectateCameraState then
            spectateCameraState={cameraType=camera.CameraType,subject=camera.CameraSubject,
                cframe=camera.CFrame,mouseBehavior=UserInputService.MouseBehavior}
        end
        if camera then camera.CameraType=Enum.CameraType.Scriptable end
    else
        local saved=spectateCameraState
        spectateCameraState=nil
        if saved then
            local camera=workspace.CurrentCamera
            if camera then
                camera.CameraType=saved.cameraType
                if saved.subject and saved.subject.Parent then camera.CameraSubject=saved.subject
                else
                    local humanoid=LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
                    if humanoid then camera.CameraSubject=humanoid end
                end
                camera.CFrame=saved.cframe
            end
            UserInputService.MouseBehavior=saved.mouseBehavior
        end
    end
end
local spectateLayout
local spectateExpanded=true
local spectateResize
local function setSpectateMinimized(value)
    if spectateExpanded==not value then return end
    releaseSpectateMouse()
    if value then spectateLayout.expandedHeight=spectateWindow.Size.Y.Offset end
    spectateExpanded=not value
    spectateControls.Visible=spectateExpanded; spectateViewport.Visible=spectateExpanded
    spectateResize.Visible=spectateExpanded
    spectateWindow.Size=UDim2.fromOffset(spectateWindow.Size.X.Offset,value and 32 or spectateLayout.expandedHeight)
    spectateMinButton.Text=value and "+" or "-"
end
local function stopSpectatePreview()
    spectatingPlayer=nil; spectateWindow.Visible=false; spectateTitle.Text="Spectate Preview"
    releaseSpectateMouse()
    setSpectateFullScreen(false)
    disconnectSpectateCharacter(); spectateCloneDirty=false
    spectateSourceCharacter=nil; table.clear(spectatePartPairs)
    if spectateClone then spectateClone:Destroy(); spectateClone=nil end
    for _,clone in ipairs(spectateBackground) do clone:Destroy() end
    table.clear(spectateBackground); spectateBackgroundCenter=nil
end
local function startSpectatePreview(target)
    if not target then return false end
    releaseSpectateMouse()
    spectatingPlayer=target; spectateWindow.Visible=true
    spectateControls.Visible=spectateExpanded; spectateViewport.Visible=spectateExpanded
    spectateTitle.Text="Watching "..target.Name
    rebuildSpectateClone(target.Character)
    spectateBackgroundCenter=nil
    local root=target.Character and target.Character:FindFirstChild("HumanoidRootPart")
    updateSpectateHeading(root)
    setSpectateFollow(true)
    spectateYaw=0; spectatePitch=0.25; spectateDistance=9
    return true
end
spectateMinButton.MouseButton1Click:Connect(function() setSpectateMinimized(spectateExpanded) end)
spectateFollowButton.MouseButton1Click:Connect(function() setSpectateFollow(not spectateFollow) end)
local function setSpectatePinned(value)
    spectatePin=value==true; spectatePinButton.Text=spectatePin and "ON" or "Pin"
    spectatePinButton.BackgroundColor3=spectatePin and Color3.fromRGB(145,108,45) or Color3.fromRGB(52,48,67)
end
spectatePinButton.MouseButton1Click:Connect(function() setSpectatePinned(not spectatePin) end)
spectateFullButton.MouseButton1Click:Connect(function()
    if state.freecamEnabled and not spectateFullScreen then
        notifyLucid("Spectate","Disable Freecam before full-screen view",Color3.fromRGB(220,125,95))
        return
    end
    setSpectateFullScreen(not spectateFullScreen)
end)
spectateCloseButton.MouseButton1Click:Connect(stopSpectatePreview)
spectateResize=makeResizableWindow(spectateWindow,210,170)
spectateLayout=registerDetachableWindow(spectateWindow,function() return spectatePin end,function() return spectatingPlayer~=nil end,
    setSpectatePinned,function(value) if value and spectatingPlayer then spectateWindow.Visible=true elseif not value then stopSpectatePreview() end end,
    function() return not spectateExpanded end,setSpectateMinimized)
local function pointerOverSpectatePreview()
    local mouse=UserInputService:GetMouseLocation()
    local pos=spectateViewport.AbsolutePosition
    local size=spectateViewport.AbsoluteSize
    return spectateWindow.Visible and spectateViewport.Visible
        and mouse.X>=pos.X and mouse.X<=pos.X+size.X
        and mouse.Y>=pos.Y and mouse.Y<=pos.Y+size.Y
end
track(UserInputService.InputBegan:Connect(function(input,processed)
    if spectatingPlayer and input.UserInputType==Enum.UserInputType.MouseButton2
        and not UserInputService:GetFocusedTextBox()
        and (spectateFullScreen or pointerOverSpectatePreview()) then
        if not spectateRightMouse then spectateMouseBehavior=UserInputService.MouseBehavior end
        spectateRightMouse=true
        UserInputService.MouseBehavior=Enum.MouseBehavior.LockCurrentPosition
    end
end))
track(UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType==Enum.UserInputType.MouseButton2 and spectateRightMouse then
        releaseSpectateMouse()
    end
end))
track(UserInputService.WindowFocusReleased:Connect(releaseSpectateMouse))
track(UserInputService.InputChanged:Connect(function(input)
    if spectatingPlayer and spectateRightMouse and input.UserInputType==Enum.UserInputType.MouseMovement then
        if input.Delta.X~=0 or input.Delta.Y~=0 then setSpectateFollow(false) end
        spectateYaw=spectateYaw-input.Delta.X*0.004
        spectatePitch=math.clamp(spectatePitch+input.Delta.Y*0.004,-1.15,1.15)
    elseif spectatingPlayer and input.UserInputType==Enum.UserInputType.MouseWheel
        and not UserInputService:GetFocusedTextBox()
        and (spectateFullScreen or pointerOverSpectatePreview()) then
        spectateDistance=math.clamp(spectateDistance-input.Position.Z*1.5,5,45)
    end
end))
local spectatePreviewElapsed=0
track(RunService.RenderStepped:Connect(function(dt)
    if not spectatingPlayer then return end
    if not spectatingPlayer.Parent then stopSpectatePreview(); return end
    if not spectateFullScreen and (not spectateWindow.Visible or not spectateViewport.Visible) then return end
    local character=spectatingPlayer.Character
    if character~=spectateSourceCharacter then rebuildSpectateClone(character); spectateBackgroundCenter=nil end
    local root=character and character:FindFirstChild("HumanoidRootPart")
    if not root then return end
    updateSpectateHeading(root)
    spectatePreviewElapsed+=dt
    local refreshPreview=spectatePreviewElapsed>=1/30
    if refreshPreview then
        spectatePreviewElapsed=0
        if spectateCloneDirty and os.clock()-spectateCloneAt>=0.25 then rebuildSpectateClone(character) end
        for _,pair in ipairs(spectatePartPairs) do
            local source,clonePart=pair[1],pair[2]
            if source.Parent and clonePart.Parent then
                clonePart.CFrame=source.CFrame; clonePart.Transparency=source.Transparency
                if clonePart.LocalTransparencyModifier~=0 then clonePart.LocalTransparencyModifier=0 end
            end
        end
    end
    if not refreshPreview and not spectateFullScreen then return end
    local focus=root.Position+Vector3.new(0,1.5,0)
    local cp=math.cos(spectatePitch)
    local yaw=spectateFollow and (spectateHeading+spectateYaw) or spectateYaw
    local offset=Vector3.new(math.sin(yaw)*cp,math.sin(spectatePitch),math.cos(yaw)*cp)*spectateDistance
    spectateCamera.CFrame=CFrame.lookAt(focus+offset,focus)
    if spectateFullScreen then
        local camera=workspace.CurrentCamera
        if camera then camera.CameraType=Enum.CameraType.Scriptable; camera.CFrame=spectateCamera.CFrame end
    else
        refreshSpectateBackground(root.Position,character)
    end
end))
actionButton("Spectate GoTo Player", function(button)
    local target = gotoApi.find(gotoApi.box.Text)
    if startSpectatePreview(target) then button.Text="Previewing "..target.Name
    else button.Text="Player not found" end
end)
actionButton("Stop Spectating", function()
    stopSpectatePreview()
    if state.cameraFollowApi and state.cameraFollowApi.stop then state.cameraFollowApi.stop() end
end)
addCleanup(stopSpectatePreview)
end
actionButton("Copy GoTo Player ID", function(button)
    local target=gotoApi.find(gotoApi.box.Text)
    if target and setclipboard then setclipboard(tostring(target.UserId)); button.Text="Copied "..target.Name.." ID"
    else button.Text="Player/clipboard unavailable" end
end)

-- Camera controls preserve the previous camera before Freecam takes ownership.
useCategory("Camera")
sectionLabel("Camera Tools", nextOrder())
local fovRow = rowFrame(nextOrder())
create("TextLabel", { Size=UDim2.new(0.55,0,1,0), BackgroundTransparency=1, Text="Field of view",
    TextColor3=Color3.fromRGB(210,210,220), TextSize=13, Font=Enum.Font.Gotham,
    TextXAlignment=Enum.TextXAlignment.Left, Parent=fovRow })
local fovBox = styledBox(fovRow, { Size=UDim2.new(0,70,0,24), Position=UDim2.new(1,-70,0.5,-12), Text="70" })
fovBox.FocusLost:Connect(function()
    state.fovValue = math.clamp(tonumber(fovBox.Text) or state.fovValue, 1, 120)
    fovBox.Text = tostring(state.fovValue)
    if workspace.CurrentCamera then workspace.CurrentCamera.FieldOfView = state.fovValue end
end)
createToggle("Lock FOV", nextOrder(), false, function(on) state.fovLocked = on end)
local freecamSpeedRow=rowFrame(nextOrder())
create("TextLabel",{Size=UDim2.new(1,-78,1,0),BackgroundTransparency=1,Text="Freecam speed",
    TextColor3=Color3.fromRGB(210,210,220),TextSize=13,Font=Enum.Font.Gotham,
    TextXAlignment=Enum.TextXAlignment.Left,Parent=freecamSpeedRow})
local freecamSpeedBox=styledBox(freecamSpeedRow,{Size=UDim2.new(0,70,0,24),Position=UDim2.new(1,-70,0.5,-12),Text="50"})
freecamSpeedBox.FocusLost:Connect(function()
    state.freecamSpeed=math.clamp(tonumber(freecamSpeedBox.Text) or state.freecamSpeed,1,500)
    freecamSpeedBox.Text=tostring(state.freecamSpeed)
end)
local function setNoCameraShake(on)
    state.noCameraShake=on
    pcall(function() RunService:UnbindFromRenderStep("LucidNoCameraShake") end)
    if state.setMonsterShakeWatcher then state.setMonsterShakeWatcher(on) end
    if state.refreshWormEventProtection then state.refreshWormEventProtection() end
    if on then
        RunService:BindToRenderStep("LucidNoCameraShake",Enum.RenderPriority.Last.Value,function()
            local humanoid=LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
            if humanoid and humanoid.CameraOffset~=Vector3.zero then
                local strength=state.cameraShakeStrength
                local removal=strength=="Light" and 0.35 or (strength=="Medium" and 0.7 or 1)
                humanoid.CameraOffset=humanoid.CameraOffset*(1-removal)
            end
        end)
    else
        local humanoid=LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
        if humanoid then humanoid.CameraOffset=Vector3.zero end
    end
end
do
    -- Observe only the post-camera, translation-only monster jitter. Do not
    -- unbind its callback: audio, tint and vibration must continue normally.
    local cameraConnection=nil
    local observedCamera=nil
    local previous=nil
    local latest=nil
    local candidate=nil
    local observing=false
    local frameChanges=0
    local function beginFrame()
        observing=state.noCameraShake and game.PlaceId==136070094363960
        candidate=nil; frameChanges=0
        if not observing then return end
        local camera=workspace.CurrentCamera
        if camera~=observedCamera then
            if cameraConnection then cameraConnection:Disconnect() end
            observedCamera=camera
            cameraConnection=camera and camera:GetPropertyChangedSignal("CFrame"):Connect(function()
                previous=latest; latest=camera.CFrame
                if observing and previous then
                    frameChanges+=1; candidate={previous,latest}
                end
            end) or nil
        end
        latest=camera and camera.CFrame
    end
    local function endFrame()
        observing=false
        local fear=Lighting:FindFirstChild("MonsterFearCC")
        if frameChanges<2 or not candidate or not fear or not fear:IsA("ColorCorrectionEffect")
            or fear.TintColor==Color3.new(1,1,1) or workspace.CurrentCamera~=observedCamera then return end
        local delta=candidate[1]:ToObjectSpace(candidate[2])
        local _,angle=delta:ToAxisAngle()
        if math.abs(angle)<0.00001 and math.abs(delta.Position.Z)<0.00001
            and delta.Position.Magnitude<8 then
            local strength=state.cameraShakeStrength
            local removal=strength=="Light" and 0.35 or (strength=="Medium" and 0.7 or 1)
            observedCamera.CFrame=candidate[2]:Lerp(candidate[1],removal)
        end
    end
    state.setMonsterShakeWatcher=function(on)
        observing=false; candidate=nil
        RunService:UnbindFromRenderStep("LucidMonsterShakeBegin")
        RunService:UnbindFromRenderStep("LucidMonsterShakeEnd")
        if on and game.PlaceId==136070094363960 then
            RunService:BindToRenderStep("LucidMonsterShakeBegin",Enum.RenderPriority.Camera.Value-1,beginFrame)
            RunService:BindToRenderStep("LucidMonsterShakeEnd",Enum.RenderPriority.Camera.Value+2,endFrame)
        elseif cameraConnection then
            cameraConnection:Disconnect(); cameraConnection=nil; observedCamera=nil
        end
    end
    addCleanup(function()
        observing=false
        if cameraConnection then cameraConnection:Disconnect() end
        RunService:UnbindFromRenderStep("LucidMonsterShakeBegin")
        RunService:UnbindFromRenderStep("LucidMonsterShakeEnd")
        RunService:UnbindFromRenderStep("LucidNoCameraShake")
    end)
end
local shakeStrengthButton=actionButton("Camera Shake Strength: Strong",function(button)
    local current=state.cameraShakeStrength
    state.cameraShakeStrength=current=="Light" and "Medium" or (current=="Medium" and "Strong" or "Light")
    button.Text="Camera Shake Strength: "..state.cameraShakeStrength
end)
createToggle("Remove Camera Shake",nextOrder(),false,setNoCameraShake)
local savedCamera = nil
local freecamCFrame = nil
local freecamYaw = 0
local freecamPitch = 0
local function releaseFreecamMouse()
    UserInputService.MouseBehavior=Enum.MouseBehavior.Default
    UserInputService.MouseIconEnabled=true
    -- Potassium/Roblox may apply the previous frame's LockCenter after this
    -- callback. Release it again after that frame has completed.
    task.defer(function()
        if not state.freecamEnabled then
            UserInputService.MouseBehavior=Enum.MouseBehavior.Default
            UserInputService.MouseIconEnabled=true
        end
    end)
    task.delay(0.08,function()
        if not state.freecamEnabled then
            UserInputService.MouseBehavior=Enum.MouseBehavior.Default
            UserInputService.MouseIconEnabled=true
        end
    end)
end
local _, fireFreecam, setFreecam = createToggle("Freecam", nextOrder(), false, function(on)
    state.freecamEnabled = on
    local camera = workspace.CurrentCamera
    if not camera then if not on then releaseFreecamMouse() end; return end
    if on then
        if state.mouseUnlockEnabled and toggleRegistry["Unlock Mouse"] then
            toggleRegistry["Unlock Mouse"](false)
        end
        if state.flyEnabled then
            setFly(false)
            notifyLucid("Compatibility manager","Fly suspended while Freecam is active",Color3.fromRGB(235,175,70))
        end
        savedCamera = {
            Type=camera.CameraType, Subject=camera.CameraSubject,
            CFrame=camera.CFrame, FOV=camera.FieldOfView,
            MouseBehavior=UserInputService.MouseBehavior,
            MouseIconEnabled=UserInputService.MouseIconEnabled,
        }
        freecamCFrame = camera.CFrame
        local pitch, yaw = freecamCFrame:ToOrientation()
        freecamPitch, freecamYaw = pitch, yaw
        camera.CameraType = Enum.CameraType.Scriptable
        UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
        UserInputService.MouseIconEnabled = false
        ContextActionService:BindActionAtPriority(
            "LucidFreecamSink",
            function() return Enum.ContextActionResult.Sink end,
            false,
            Enum.ContextActionPriority.High.Value + 100,
            Enum.PlayerActions.CharacterForward,
            Enum.PlayerActions.CharacterBackward,
            Enum.PlayerActions.CharacterLeft,
            Enum.PlayerActions.CharacterRight,
            Enum.PlayerActions.CharacterJump
        )
    elseif savedCamera then
        ContextActionService:UnbindAction("LucidFreecamSink")
        camera.CameraType = savedCamera.Type
        camera.CameraSubject = savedCamera.Subject
        camera.CFrame = savedCamera.CFrame
        if not state.fovLocked then camera.FieldOfView = savedCamera.FOV end
        savedCamera, freecamCFrame = nil, nil
        releaseFreecamMouse()
    elseif not on then
        releaseFreecamMouse()
    end
end)
addCleanup(function()
    pcall(function() RunService:UnbindFromRenderStep("LucidNoCameraShake") end)
    ContextActionService:UnbindAction("LucidFreecamSink")
    if state.freecamEnabled and savedCamera and workspace.CurrentCamera then
        local camera=workspace.CurrentCamera
        camera.CameraType=savedCamera.Type; camera.CameraSubject=savedCamera.Subject
        camera.CFrame=savedCamera.CFrame; camera.FieldOfView=savedCamera.FOV
    end
    state.freecamEnabled=false; releaseFreecamMouse()
end)
state.initializeMouseUnlock=function()
    local binding="LucidUnlockMouse"
    local savedMouse=nil
    local function applyUnlockedMouse()
        if not state.mouseUnlockEnabled then return end
        if UserInputService.MouseBehavior~=Enum.MouseBehavior.Default then
            UserInputService.MouseBehavior=Enum.MouseBehavior.Default
        end
        if not UserInputService.MouseIconEnabled then
            UserInputService.MouseIconEnabled=true
        end
    end
    local _,fireUnlockMouse=createToggle("Unlock Mouse",nextOrder(),false,function(on)
        state.mouseUnlockEnabled=on
        RunService:UnbindFromRenderStep(binding)
        if on then
            if state.freecamEnabled then setFreecam(false) end
            if not savedMouse then
                savedMouse={Behavior=UserInputService.MouseBehavior,IconEnabled=UserInputService.MouseIconEnabled}
            end
            applyUnlockedMouse()
            RunService:BindToRenderStep(binding,Enum.RenderPriority.Last.Value+10,applyUnlockedMouse)
        else
            local restore=savedMouse; savedMouse=nil
            if restore then
                UserInputService.MouseBehavior=restore.Behavior
                UserInputService.MouseIconEnabled=restore.IconEnabled
            end
        end
    end)
    state.fireUnlockMouse=fireUnlockMouse
    addCleanup(function()
        state.mouseUnlockEnabled=false; RunService:UnbindFromRenderStep(binding)
        if savedMouse then
            UserInputService.MouseBehavior=savedMouse.Behavior
            UserInputService.MouseIconEnabled=savedMouse.IconEnabled
            savedMouse=nil
        end
        state.fireUnlockMouse=nil
    end)
end
state.initializeMouseUnlock()
actionButton("First Person", function() LocalPlayer.CameraMode = Enum.CameraMode.LockFirstPerson end)
actionButton("Third Person / Restore", function()
    LocalPlayer.CameraMode = Enum.CameraMode.Classic
    if state.cameraFollowApi and state.cameraFollowApi.stop then state.cameraFollowApi.stop() end
    if state.freecamEnabled then setFreecam(false) end
    local camera = workspace.CurrentCamera
    local h = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
    if camera and h then camera.CameraType = Enum.CameraType.Custom; camera.CameraSubject = h end
    releaseFreecamMouse()
end)

-- Aim-style camera tracking, separate from the detachable Spectate Preview.
-- The camera remains attached to the local character and only rotates to keep
-- the selected player centered, similar to automatically steering Shift Lock.
do
    local followedPlayer=nil
    local followBinding="LucidCameraTarget_"..tostring(math.random(100000,999999))
    local function restoreLocalCamera()
        local camera=workspace.CurrentCamera
        local humanoid=LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
        if camera and humanoid then camera.CameraType=Enum.CameraType.Custom; camera.CameraSubject=humanoid end
    end
    local function targetPosition(player)
        local character=player and player.Character
        if not character then return nil end
        local head=character:FindFirstChild("Head")
        local root=character:FindFirstChild("HumanoidRootPart")
        local part=(head and head:IsA("BasePart") and head) or (root and root:IsA("BasePart") and root)
        return part and part.Position or nil
    end
    local function updateCameraTarget()
        local target=followedPlayer
        if not target then return end
        local camera=workspace.CurrentCamera
        local lookAt=targetPosition(target)
        if not camera or not lookAt then return end
        local cameraPosition=camera.CFrame.Position
        local flatTarget=Vector3.new(lookAt.X,cameraPosition.Y,lookAt.Z)-cameraPosition
        if flatTarget.Magnitude<0.05 then return end

        -- Preserve the player's current vertical camera angle. Only steering
        -- yaw keeps Roblox Shift Lock's zoom, shoulder offset, and pitch intact.
        local currentLook=camera.CFrame.LookVector
        local horizontalScale=math.sqrt(math.max(0,1-currentLook.Y*currentLook.Y))
        local aimedLook=flatTarget.Unit*horizontalScale+Vector3.new(0,currentLook.Y,0)
        camera.CFrame=CFrame.lookAt(cameraPosition,cameraPosition+aimedLook,Vector3.yAxis)

        -- Roblox normally performs this rotation for Shift Lock before our
        -- post-camera correction. Apply the corrected yaw to the character too.
        local character=LocalPlayer.Character
        local humanoid=character and character:FindFirstChildOfClass("Humanoid")
        local root=character and character:FindFirstChild("HumanoidRootPart")
        if humanoid and root and humanoid.Health>0 and not humanoid.SeatPart then
            local rootTarget=Vector3.new(lookAt.X,root.Position.Y,lookAt.Z)
            if (rootTarget-root.Position).Magnitude>0.05 then
                root.CFrame=CFrame.lookAt(root.Position,rootTarget,Vector3.yAxis)
            end
        end
    end
    local function stopCameraFollow(restoreCamera)
        followedPlayer=nil
        RunService:UnbindFromRenderStep(followBinding)
        if restoreCamera~=false then restoreLocalCamera() end
    end
    local function startCameraFollow(query)
        local target=gotoApi.find(query)
        if not target or target==LocalPlayer then return false,"Player not found" end
        stopCameraFollow(false)
        if state.freecamEnabled then setFreecam(false) end
        followedPlayer=target
        restoreLocalCamera()
        RunService:BindToRenderStep(followBinding,Enum.RenderPriority.Camera.Value+1,updateCameraTarget)
        return true,target.Name
    end
    state.cameraFollowApi={start=startCameraFollow,stop=stopCameraFollow,getPlayer=function() return followedPlayer end}
    track(Players.PlayerRemoving:Connect(function(player)
        if player==followedPlayer then
            stopCameraFollow(true)
            notifyLucid("Camera follow stopped",player.Name.." left the server",Color3.fromRGB(235,175,70))
        end
    end))
    track(workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
        if followedPlayer then restoreLocalCamera() end
    end))
    addCleanup(function() stopCameraFollow(true); state.cameraFollowApi=nil end)
end

sectionLabel("Clean Photo Mode",nextOrder())
do
    local hiddenVisuals={}
    local hiddenWindows={}
    local savedMainVisible=true
    local savedBackpackEnabled=true
    local photoStartedFreecam=false
    local function rememberVisual(instance,property)
        if hiddenVisuals[instance] then return end
        local ok,value=pcall(function() return instance[property] end)
        if ok then hiddenVisuals[instance]={property=property,value=value}; pcall(function() instance[property]=false end) end
    end
    local function lucidEspVisual(instance)
        local ancestor=instance.Parent
        while ancestor and ancestor~=game do
            if ancestor.Name:match("_LucidESP$") or ancestor.Name=="LucidHazardGhost"
                or ancestor.Name:match("^LucidWaypoint_") then return true end
            ancestor=ancestor.Parent
        end
        return instance.Name:match("^Lucid.*ESP")~=nil
            or instance.Name:match("^Lucid.*PlayerHighlight$")~=nil
            or instance.Name=="GhostOutline" or instance.Name=="GhostLabel"
    end
    local function hideEspVisual(instance)
        if not lucidEspVisual(instance) then return end
        if instance:IsA("Highlight") or instance:IsA("BillboardGui") then rememberVisual(instance,"Enabled")
        elseif instance:IsA("BoxHandleAdornment") then rememberVisual(instance,"Visible") end
    end
    local function hideCustomBackpack(instance)
        local lower=instance.Name:lower()
        if not (lower:find("backpack",1,true) or lower:find("hotbar",1,true)) then return end
        if instance:IsA("ScreenGui") then rememberVisual(instance,"Enabled")
        elseif instance:IsA("GuiObject") then rememberVisual(instance,"Visible") end
    end
    local function scanPhotoVisuals()
        for _,instance in ipairs(screenGui:GetDescendants()) do hideEspVisual(instance) end
        for _,instance in ipairs(workspace:GetDescendants()) do hideEspVisual(instance) end
        local playerGui=LocalPlayer:FindFirstChildOfClass("PlayerGui")
        if playerGui then for _,instance in ipairs(playerGui:GetDescendants()) do hideCustomBackpack(instance) end end
    end
    local function restorePhotoVisuals()
        for instance,record in pairs(hiddenVisuals) do
            if instance and instance.Parent then pcall(function() instance[record.property]=record.value end) end
        end
        table.clear(hiddenVisuals)
    end
    local function setPhotoMode(on)
        if state.photoModeEnabled==on then return end
        state.photoModeEnabled=on
        if on then
            savedMainVisible=mainFrame.Visible
            table.clear(hiddenWindows)
            if notificationHost and notificationHost.Parent then
                hiddenWindows[notificationHost]=notificationHost.Visible; notificationHost.Visible=false
            end
            state.refreshLucidDockVisibility()
            for _,item in ipairs(detachableWindows) do
                if item.window and item.window.Parent then hiddenWindows[item.window]=item.window.Visible; item.window.Visible=false end
            end
            local starterGui=game:GetService("StarterGui")
            pcall(function() savedBackpackEnabled=starterGui:GetCoreGuiEnabled(Enum.CoreGuiType.Backpack) end)
            pcall(function() starterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack,false) end)
            scanPhotoVisuals()
            photoStartedFreecam=not state.freecamEnabled
            if photoStartedFreecam then setFreecam(true) end
            mainFrame.Visible=false
        else
            restorePhotoVisuals()
            pcall(function() game:GetService("StarterGui"):SetCoreGuiEnabled(Enum.CoreGuiType.Backpack,savedBackpackEnabled) end)
            for window,wasVisible in pairs(hiddenWindows) do if window and window.Parent then window.Visible=wasVisible end end
            table.clear(hiddenWindows)
            state.refreshLucidDockVisibility()
            if photoStartedFreecam and state.freecamEnabled then setFreecam(false) end
            photoStartedFreecam=false; mainFrame.Visible=savedMainVisible
            notifyLucid("Photo Mode disabled","Backpack, ESP and Lucid windows restored",Color3.fromRGB(75,210,120))
        end
    end
    local _,_,photoModeSetter=createToggle("Photo Mode — Clean Freecam",nextOrder(),false,setPhotoMode)
    setPhotoModeToggle=photoModeSetter
    track(screenGui.DescendantAdded:Connect(function(instance) if state.photoModeEnabled then task.defer(hideEspVisual,instance) end end))
    track(workspace.DescendantAdded:Connect(function(instance) if state.photoModeEnabled then task.defer(hideEspVisual,instance) end end))
    local playerGui=LocalPlayer:FindFirstChildOfClass("PlayerGui")
    if playerGui then track(playerGui.DescendantAdded:Connect(function(instance) if state.photoModeEnabled then task.defer(hideCustomBackpack,instance) end end)) end
    addCleanup(function() if state.photoModeEnabled then setPhotoMode(false) end end)
end

sectionLabel("Photo Isolation",nextOrder())
state.initializePhotoIsolation=function()
    local exceptions={}
    local sessionHiddenNames={}
    local originals={}
    local nameVisuals=setmetatable({},{__mode="k"})
    local nameVisualsPrimed=false
    local characterConnections={}
    local isolationEnabled=false
    local inputRow=rowFrame(nextOrder(),30)
    local inputBox=styledBox(inputRow,{Size=UDim2.new(1,-72,0,26),Text="",PlaceholderText="Player username/display name"})
    local addButton=create("TextButton",{Size=UDim2.new(0,30,0,26),Position=UDim2.new(1,-64,0,0),
        BackgroundColor3=Color3.fromRGB(48,105,67),BorderSizePixel=0,Text="+",TextColor3=Color3.new(1,1,1),
        TextSize=18,Font=Enum.Font.GothamBold,Parent=inputRow})
    local removeButton=create("TextButton",{Size=UDim2.new(0,30,0,26),Position=UDim2.new(1,-30,0,0),
        BackgroundColor3=Color3.fromRGB(95,55,60),BorderSizePixel=0,Text="-",TextColor3=Color3.new(1,1,1),
        TextSize=18,Font=Enum.Font.GothamBold,Parent=inputRow})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=addButton}); create("UICorner",{CornerRadius=UDim.new(0,5),Parent=removeButton})
    local status=create("TextLabel",{Size=UDim2.new(1,0,0,24),BackgroundTransparency=1,Text="Visible with you: nobody",
        TextColor3=Color3.fromRGB(155,190,165),TextSize=10,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,
        TextTruncate=Enum.TextTruncate.AtEnd,LayoutOrder=nextOrder(),Parent=currentSection})

    local function remember(instance,property,value)
        local record=originals[instance]
        if not record then record={}; originals[instance]=record end
        if record[property]==nil then record[property]=value end
    end
    local function hideObject(object)
        if object:IsA("BasePart") then
            remember(object,"LocalTransparencyModifier",object.LocalTransparencyModifier); object.LocalTransparencyModifier=1
        elseif object:IsA("ParticleEmitter") or object:IsA("Trail") or object:IsA("Beam")
            or object:IsA("BillboardGui") or object:IsA("SurfaceGui") or object:IsA("Highlight") then
            remember(object,"Enabled",object.Enabled); object.Enabled=false
        elseif object:IsA("Humanoid") then
            remember(object,"DisplayDistanceType",object.DisplayDistanceType); object.DisplayDistanceType=Enum.HumanoidDisplayDistanceType.None
            remember(object,"NameDisplayDistance",object.NameDisplayDistance); object.NameDisplayDistance=0
            remember(object,"HealthDisplayDistance",object.HealthDisplayDistance); object.HealthDisplayDistance=0
            remember(object,"DisplayName",object.DisplayName); pcall(function() object.DisplayName=" " end)
        end
    end
    local function shouldHide(player)
        return player~=LocalPlayer and (sessionHiddenNames[player.Name]==true
            or (isolationEnabled and not exceptions[player.Name]))
    end
    local function applyPlayer(player)
        local character=player.Character
        if not character or not shouldHide(player) then return end
        hideObject(character)
        for _,object in ipairs(character:GetDescendants()) do hideObject(object) end
    end
    local function hidePlayerNameVisual(object)
        if object:IsA("BillboardGui") or object:IsA("SurfaceGui") then
            local adornee=object.Adornee
            local character=adornee and adornee:FindFirstAncestorOfClass("Model")
            local player=character and Players:GetPlayerFromCharacter(character)
            if player and shouldHide(player) then hideObject(object) end
        elseif (object:IsA("TextLabel") or object:IsA("TextButton"))
            and not object:IsDescendantOf(screenGui) then
            -- Some games place overhead names in a separate GUI with no Adornee.
            -- Hide only exact player-name text, not unrelated signs or chat.
            local text=object.Text:gsub("<.->",""):match("^%s*(.-)%s*$"):lower()
            for _,player in ipairs(Players:GetPlayers()) do
                if shouldHide(player) and (text==player.Name:lower() or text==player.DisplayName:lower()) then
                    remember(object,"Visible",object.Visible); object.Visible=false
                    break
                end
            end
        end
    end
    local function cacheNameVisual(object)
        if object:IsA("BillboardGui") or object:IsA("SurfaceGui")
            or object:IsA("TextLabel") or object:IsA("TextButton") then
            if object:IsDescendantOf(screenGui) then return end
            nameVisuals[object]=true
            if isolationEnabled or next(sessionHiddenNames) then hidePlayerNameVisual(object) end
        end
    end
    local function primeNameVisuals()
        if nameVisualsPrimed then return end
        nameVisualsPrimed=true
        task.spawn(function()
            local function scanTree(root)
                local pending={root}
                local count=0
                while #pending>0 and screenGui.Parent do
                    local object=pending[#pending]
                    pending[#pending]=nil
                    cacheNameVisual(object)
                    for _,child in ipairs(object:GetChildren()) do pending[#pending+1]=child end
                    count+=1
                    if count%200==0 then task.wait() end
                end
            end
            scanTree(workspace)
            local playerGui=LocalPlayer:FindFirstChildOfClass("PlayerGui")
            if playerGui then scanTree(playerGui) end
            pcall(function() scanTree(game:GetService("CoreGui")) end)
        end)
    end
    local function scanPlayerNameVisuals()
        for object in pairs(nameVisuals) do
            if object.Parent then hidePlayerNameVisual(object)
            else nameVisuals[object]=nil end
        end
    end
    local function restoreAll()
        for object,properties in pairs(originals) do
            if object and object.Parent then
                for property,value in pairs(properties) do pcall(function() object[property]=value end) end
            end
        end
        table.clear(originals)
    end
    local function refresh()
        restoreAll()
        if isolationEnabled or next(sessionHiddenNames) then
            for _,player in ipairs(Players:GetPlayers()) do applyPlayer(player) end
            primeNameVisuals()
            scanPlayerNameVisuals()
        end
    end
    local function updateStatus()
        local names={}; for name in pairs(exceptions) do table.insert(names,name) end
        table.sort(names,function(a,b) return a:lower()<b:lower() end)
        status.Text=#names>0 and ("Visible with you: "..table.concat(names,", ")) or "Visible with you: nobody"
    end
    local function watchPlayer(player)
        if player==LocalPlayer or characterConnections[player] then return end
        characterConnections[player]=track(player.CharacterAdded:Connect(function(character)
            if shouldHide(player) then
                task.defer(function() if character.Parent then applyPlayer(player) end end)
            end
        end))
    end
    local function addException()
        local player=gotoApi.find(inputBox.Text)
        if not player or player==LocalPlayer then inputBox.Text="Player not found"; return end
        exceptions[player.Name]=true; inputBox.Text=""; updateStatus(); refresh()
    end
    local function removeException()
        local query=inputBox.Text:match("^%s*(.-)%s*$"):lower()
        if query=="" then inputBox.Text="Enter a player name"; return end
        local removed=nil
        for name in pairs(exceptions) do if name:lower():sub(1,#query)==query then removed=name; break end end
        if removed then exceptions[removed]=nil end
        inputBox.Text=""; updateStatus(); refresh()
    end
    addButton.MouseButton1Click:Connect(addException); removeButton.MouseButton1Click:Connect(removeException)
    inputBox.FocusLost:Connect(function(enterPressed) if enterPressed then addException() end end)
    local function startReconcile()
        state.photoIsolationGeneration=(state.photoIsolationGeneration or 0)+1
        if isolationEnabled or next(sessionHiddenNames) then
            local generation=state.photoIsolationGeneration
            task.spawn(function()
                while (isolationEnabled or next(sessionHiddenNames))
                    and state.photoIsolationGeneration==generation and screenGui.Parent do
                    task.wait(2)
                    if (isolationEnabled or next(sessionHiddenNames))
                        and state.photoIsolationGeneration==generation then
                        for _,player in ipairs(Players:GetPlayers()) do applyPlayer(player) end
                        scanPlayerNameVisuals()
                    end
                end
            end)
        end
    end
    state.photoIsolationSessionApi={
        hide=function(query)
            local player=gotoApi.find(query)
            if not player or player==LocalPlayer then return false,"Player not found" end
            sessionHiddenNames[player.Name]=true
            refresh(); startReconcile()
            return true,player.Name
        end,
        unhide=function(query)
            local needle=tostring(query or ""):match("^%s*(.-)%s*$"):lower()
            if needle=="" then return false,"Enter a player name" end
            local player=gotoApi.find(query)
            if player and sessionHiddenNames[player.Name] then needle=player.Name:lower() end
            local matched=nil
            for name in pairs(sessionHiddenNames) do
                if name:lower()==needle then matched=name; break end
                if name:lower():sub(1,#needle)==needle then
                    if matched then return false,"Multiple hidden players match" end
                    matched=name
                end
            end
            if not matched then return false,"Player is not hidden by this command" end
            sessionHiddenNames[matched]=nil
            if isolationEnabled then exceptions[matched]=true; updateStatus() end
            refresh(); startReconcile()
            return true,matched
        end,
    }
    createToggle("Photo Isolation — Hide Other Players",nextOrder(),false,function(on)
        isolationEnabled=on; state.photoIsolationEnabled=on; refresh(); startReconcile()
    end)
    track(Players.PlayerAdded:Connect(function(player) watchPlayer(player); if shouldHide(player) then task.defer(function() applyPlayer(player) end) end end))
    track(workspace.DescendantAdded:Connect(function(object)
        if nameVisualsPrimed then cacheNameVisual(object) end
        if not isolationEnabled and not next(sessionHiddenNames) then return end
        local character=object:FindFirstAncestorOfClass("Model")
        local player=character and Players:GetPlayerFromCharacter(character)
        if player and shouldHide(player) then hideObject(object) end
    end))
    local playerGui=LocalPlayer:FindFirstChildOfClass("PlayerGui")
    if playerGui then
        track(playerGui.DescendantAdded:Connect(function(object)
            if nameVisualsPrimed then cacheNameVisual(object) end
        end))
    end
    pcall(function()
        track(game:GetService("CoreGui").DescendantAdded:Connect(function(object)
            if nameVisualsPrimed then cacheNameVisual(object) end
        end))
    end)
    for _,player in ipairs(Players:GetPlayers()) do watchPlayer(player) end
    addCleanup(function() isolationEnabled=false; table.clear(sessionHiddenNames); restoreAll() end)
end
state.initializePhotoIsolation()

sectionLabel("Hide Named Players",nextOrder())
state.initializeNamedPlayerHider=function()
    local hiddenNames={}
    local originals={}
    local characterConnections={}
    local enabled=false
    local inputRow=rowFrame(nextOrder(),30)
    local inputBox=styledBox(inputRow,{Size=UDim2.new(1,-72,0,26),Text="",PlaceholderText="Player to hide from screen"})
    local addButton=create("TextButton",{Size=UDim2.new(0,30,0,26),Position=UDim2.new(1,-64,0,0),
        BackgroundColor3=Color3.fromRGB(70,78,115),BorderSizePixel=0,Text="+",TextColor3=Color3.new(1,1,1),
        TextSize=18,Font=Enum.Font.GothamBold,Parent=inputRow})
    local removeButton=create("TextButton",{Size=UDim2.new(0,30,0,26),Position=UDim2.new(1,-30,0,0),
        BackgroundColor3=Color3.fromRGB(95,55,60),BorderSizePixel=0,Text="-",TextColor3=Color3.new(1,1,1),
        TextSize=18,Font=Enum.Font.GothamBold,Parent=inputRow})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=addButton}); create("UICorner",{CornerRadius=UDim.new(0,5),Parent=removeButton})
    local status=create("TextLabel",{Size=UDim2.new(1,0,0,24),BackgroundTransparency=1,Text="Hidden list: nobody",
        TextColor3=Color3.fromRGB(180,175,210),TextSize=10,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,
        TextTruncate=Enum.TextTruncate.AtEnd,LayoutOrder=nextOrder(),Parent=currentSection})
    local function remember(instance,property,value)
        local record=originals[instance]
        if not record then record={}; originals[instance]=record end
        if record[property]==nil then record[property]=value end
    end
    local function hideObject(object)
        if object:IsA("BasePart") then
            remember(object,"LocalTransparencyModifier",object.LocalTransparencyModifier); object.LocalTransparencyModifier=1
        elseif object:IsA("ParticleEmitter") or object:IsA("Trail") or object:IsA("Beam")
            or object:IsA("BillboardGui") or object:IsA("SurfaceGui") or object:IsA("Highlight") then
            remember(object,"Enabled",object.Enabled); object.Enabled=false
        elseif object:IsA("Humanoid") then
            remember(object,"DisplayDistanceType",object.DisplayDistanceType); object.DisplayDistanceType=Enum.HumanoidDisplayDistanceType.None
        end
    end
    local function shouldHide(player)
        return enabled and player~=LocalPlayer and hiddenNames[player.Name]==true
    end
    local function applyPlayer(player)
        local character=player.Character
        if not character or not shouldHide(player) then return end
        for _,object in ipairs(character:GetDescendants()) do hideObject(object) end
    end
    local function restoreAll()
        for object,properties in pairs(originals) do
            if object and object.Parent then for property,value in pairs(properties) do pcall(function() object[property]=value end) end end
        end
        table.clear(originals)
    end
    local function refresh()
        restoreAll()
        if enabled then for _,player in ipairs(Players:GetPlayers()) do applyPlayer(player) end end
    end
    local function updateStatus()
        local names={}; for name in pairs(hiddenNames) do table.insert(names,name) end
        table.sort(names,function(a,b) return a:lower()<b:lower() end)
        status.Text=#names>0 and ("Hidden list: "..table.concat(names,", ")) or "Hidden list: nobody"
    end
    local function watchPlayer(player)
        if player==LocalPlayer or characterConnections[player] then return end
        characterConnections[player]=track(player.CharacterAdded:Connect(function(character)
            if shouldHide(player) then task.defer(function() if character.Parent then applyPlayer(player) end end) end
        end))
    end
    local function addPlayer()
        local player=gotoApi.find(inputBox.Text)
        if not player or player==LocalPlayer then inputBox.Text="Player not found"; return end
        hiddenNames[player.Name]=true; inputBox.Text=""; watchPlayer(player); updateStatus(); refresh()
    end
    local function removePlayer()
        local query=inputBox.Text:match("^%s*(.-)%s*$"):lower()
        if query=="" then inputBox.Text="Enter a player name"; return end
        local removed=nil
        for name in pairs(hiddenNames) do if name:lower():sub(1,#query)==query then removed=name; break end end
        if removed then hiddenNames[removed]=nil end
        inputBox.Text=""; updateStatus(); refresh()
    end
    addButton.MouseButton1Click:Connect(addPlayer); removeButton.MouseButton1Click:Connect(removePlayer)
    inputBox.FocusLost:Connect(function(enterPressed) if enterPressed then addPlayer() end end)
    createToggle("Hide Named Players",nextOrder(),false,function(on) enabled=on; refresh() end)
    local clearButton=create("TextButton",{Size=UDim2.new(1,0,0,28),BackgroundColor3=Color3.fromRGB(85,48,62),BorderSizePixel=0,
        Text="Clear Hidden Player List",TextColor3=Color3.fromRGB(235,225,240),TextSize=11,Font=Enum.Font.GothamSemibold,
        LayoutOrder=nextOrder(),Parent=currentSection})
    create("UICorner",{CornerRadius=UDim.new(0,6),Parent=clearButton})
    clearButton.MouseButton1Click:Connect(function()
        table.clear(hiddenNames); updateStatus(); refresh(); clearButton.Text="Hidden list cleared"
        task.delay(1,function() if clearButton.Parent then clearButton.Text="Clear Hidden Player List" end end)
    end)
    track(Players.PlayerAdded:Connect(function(player) watchPlayer(player); if shouldHide(player) then task.defer(function() applyPlayer(player) end) end end))
    track(workspace.DescendantAdded:Connect(function(object)
        if not enabled then return end
        local character=object:FindFirstAncestorOfClass("Model")
        local player=character and Players:GetPlayerFromCharacter(character)
        if player and shouldHide(player) then hideObject(object) end
    end))
    for _,player in ipairs(Players:GetPlayers()) do watchPlayer(player) end
    state.namedPlayerHiderApi={
        getNames=function() local names={}; for name in pairs(hiddenNames) do table.insert(names,name) end; return names end,
        setNames=function(names)
            table.clear(hiddenNames)
            if type(names)=="table" then for _,name in ipairs(names) do if type(name)=="string" then hiddenNames[name]=true end end end
            updateStatus(); refresh()
        end,
    }
    addCleanup(function() enabled=false; restoreAll() end)
end
state.initializeNamedPlayerHider()

-- In-memory waypoints are intentionally per-place and do not move between games.
useCategory("Waypoints")
sectionLabel("Named Waypoints", nextOrder())
local waypointRow = rowFrame(nextOrder())
local waypointBox = styledBox(waypointRow, { Size=UDim2.new(1,0,0,26), Text="Home", PlaceholderText="Waypoint name" })
local waypoints = {}
local waypointMarkers={}
local waypointMarkersEnabled=false
local waypointSortMode="Alphabetical"
local lastSelectedWaypoint=nil
local pendingOverwrite=nil
local refreshWaypointDropdown = function() end
local function renameWaypoint(name,newName)
    local point=name and waypoints[name]
    if not point or newName=="" then return false,"Select a waypoint and enter a new name" end
    if newName~=name and waypoints[newName] then return false,"Name already exists" end
    waypoints[name]=nil; waypoints[newName]=point
    if lastSelectedWaypoint==name then lastSelectedWaypoint=newName end
    if waypointBox.Text==name then waypointBox.Text=newName end
    if pendingOverwrite==name then pendingOverwrite=nil end
    refreshWaypointDropdown()
    return true,"Renamed to "..newName
end
local function sortWaypointNames(names)
    local sortRoot=LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    table.sort(names,function(a,b)
        if waypointSortMode=="Nearest" and sortRoot then
            local aDistance=(sortRoot.Position-waypoints[a].Position).Magnitude
            local bDistance=(sortRoot.Position-waypoints[b].Position).Magnitude
            if math.abs(aDistance-bDistance)>0.001 then return aDistance<bDistance end
        elseif waypointSortMode=="Numerical" then
            local aNumber=tonumber(tostring(a):match("[%+%-]?%d+%.?%d*"))
            local bNumber=tonumber(tostring(b):match("[%+%-]?%d+%.?%d*"))
            if aNumber and bNumber and aNumber~=bNumber then return aNumber<bNumber end
            if (aNumber~=nil)~=(bNumber~=nil) then return aNumber~=nil end
        end
        return tostring(a):lower()<tostring(b):lower()
    end)
end
actionButton("Save / Update Waypoint", function(button)
    local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    local name = waypointBox.Text:match("^%s*(.-)%s*$")
    if root and name ~= "" then
        if waypoints[name] and pendingOverwrite~=name then
            pendingOverwrite=name; button.Text="Click again to overwrite: "..name
            task.delay(2.5,function() if pendingOverwrite==name then pendingOverwrite=nil end end)
            return
        end
        pendingOverwrite=nil; waypoints[name] = root.CFrame; refreshWaypointDropdown(); button.Text = "Saved: "..name
        task.delay(1, function() if button.Parent then button.Text="Save / Update Waypoint" end end) end
end)
actionButton("Go To Waypoint", function(button)
    local ok,message=state.waypointApi.go(waypointBox.Text)
    if not ok then
        button.Text=message
        task.delay(1,function() if button.Parent then button.Text="Go To Waypoint" end end)
    end
end)
local waypointDropdownRow = rowFrame(nextOrder(), 30)
local waypointDropdownButton = create("TextButton", {
    Size=UDim2.new(1,0,0,26), BackgroundColor3=Color3.fromRGB(54,46,76),
    BorderSizePixel=0, Text=">  Quick Waypoint List", TextColor3=Color3.fromRGB(225,215,240),
    TextSize=11, Font=Enum.Font.GothamSemibold, Parent=waypointDropdownRow,
})
create("UICorner", { CornerRadius=UDim.new(0,6), Parent=waypointDropdownButton })
local waypointDropdown = create("Frame", {
    Size=UDim2.new(1,0,0,0), AutomaticSize=Enum.AutomaticSize.Y,
    BackgroundTransparency=1, Visible=false, LayoutOrder=nextOrder(), Parent=currentSection,
})
create("UIListLayout", { SortOrder=Enum.SortOrder.LayoutOrder, Padding=UDim.new(0,4), Parent=waypointDropdown })
local waypointDropdownOpen=false
local function setWaypointDropdownOpen(value)
    waypointDropdownOpen=value
    waypointDropdown.Visible=value
    waypointDropdownButton.Text=(value and "v  " or ">  ").."Quick Waypoint List"
end
waypointDropdownButton.MouseButton1Click:Connect(function() setWaypointDropdownOpen(not waypointDropdownOpen) end)
registerFavorite("Quick Waypoint List", function()
    categoryMeta["Waypoints"].setOpen(true)
    setWaypointDropdownOpen(true)
end, waypointDropdownButton)
refreshWaypointDropdown=function()
    if state.waypointApi and state.waypointApi.refreshTeleportWindow then
        state.waypointApi.refreshTeleportWindow()
    end
    for _,marker in pairs(waypointMarkers) do marker:Destroy() end
    table.clear(waypointMarkers)
    for _, child in ipairs(waypointDropdown:GetChildren()) do
        if child:IsA("GuiObject") then child:Destroy() end
    end
    local names={}
    for name in pairs(waypoints) do table.insert(names,name) end
    sortWaypointNames(names)
    if #names==0 then
        create("TextLabel", { Size=UDim2.new(1,0,0,24), BackgroundTransparency=1,
            Text="No saved waypoints", TextColor3=Color3.fromRGB(140,130,155), TextSize=10,
            Font=Enum.Font.Gotham, Parent=waypointDropdown })
        return
    end
    for index,name in ipairs(names) do
        local entry=create("Frame",{Name="WaypointEntry_"..name,Size=UDim2.new(1,0,0,28),
            BackgroundTransparency=1,LayoutOrder=index,Parent=waypointDropdown})
        local rootNow=LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
        local distance=rootNow and math.floor((rootNow.Position-waypoints[name].Position).Magnitude) or 0
        local go=create("TextButton", { Size=UDim2.new(1,-64,0,26), BackgroundColor3=Color3.fromRGB(44,39,60),
            BorderSizePixel=0, Text=name.."  ("..distance.." studs)", TextColor3=Color3.fromRGB(225,220,235),
            TextSize=11, Font=Enum.Font.Gotham, TextTruncate=Enum.TextTruncate.AtEnd, Parent=entry })
        create("UICorner", { CornerRadius=UDim.new(0,5), Parent=go })
        state.addRenameButton(entry,go,name,58,function(newName) return renameWaypoint(name,newName) end)
        local remove=create("TextButton",{Size=UDim2.new(0,28,0,26),Position=UDim2.new(1,-28,0,0),
            BackgroundColor3=Color3.fromRGB(85,45,55),BorderSizePixel=0,Text="X",TextColor3=Color3.fromRGB(255,225,230),
            TextSize=11,Font=Enum.Font.GothamBold,Parent=entry})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=remove})
        go.Activated:Connect(function() state.waypointApi.go(name) end)
        remove.MouseButton1Click:Connect(function() waypoints[name]=nil; refreshWaypointDropdown() end)
        if waypointMarkersEnabled then
            local marker=Instance.new("Part"); marker.Name="LucidWaypoint_"..name; marker.Anchored=true
            marker.CanCollide=false; marker.CanTouch=false; marker.CanQuery=false; marker.Transparency=1
            marker.Size=Vector3.new(1,1,1); marker.CFrame=waypoints[name]; marker.Parent=workspace
            local bill=Instance.new("BillboardGui"); bill.AlwaysOnTop=true; bill.Size=UDim2.new(0,150,0,30); bill.Adornee=marker; bill.Parent=marker
            local textLabel=Instance.new("TextLabel"); textLabel.Size=UDim2.new(1,0,1,0); textLabel.BackgroundTransparency=1
            textLabel.Text="◆ "..name; textLabel.TextColor3=Color3.fromRGB(255,215,70); textLabel.TextStrokeTransparency=0
            textLabel.TextSize=14; textLabel.Font=Enum.Font.GothamBold; textLabel.Parent=bill
            waypointMarkers[name]=marker
        end
    end
end
refreshWaypointDropdown()
actionButton("Sort Waypoints: Alphabetical",function(button)
    waypointSortMode=waypointSortMode=="Alphabetical" and "Numerical"
        or (waypointSortMode=="Numerical" and "Nearest" or "Alphabetical")
    button.Text="Sort Waypoints: "..waypointSortMode
    refreshWaypointDropdown()
end)
actionButton("Rename Last Selected",function(button)
    local newName=waypointBox.Text:match("^%s*(.-)%s*$")
    local _,message=renameWaypoint(lastSelectedWaypoint,newName)
    button.Text=message
end)
createToggle("Show Waypoint Markers",nextOrder(),false,function(on)
    waypointMarkersEnabled=on; refreshWaypointDropdown()
end)
addCleanup(function() for _,marker in pairs(waypointMarkers) do marker:Destroy() end end)
actionButton("Delete Waypoint", function(button)
    waypoints[waypointBox.Text:match("^%s*(.-)%s*$")] = nil
    refreshWaypointDropdown()
    button.Text="Deleted"; task.delay(1, function() if button.Parent then button.Text="Delete Waypoint" end end)
end)
do
    local returnRoot,returnCFrame
    state.waypointApi={
        save=function(name)
            name=tostring(name or ""):match("^%s*(.-)%s*$")
            local root=LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
            if not root or name=="" then return false,"Character or name unavailable" end
            waypoints[name]=root.CFrame; waypointBox.Text=name; refreshWaypointDropdown(); return true,"Saved waypoint "..name
        end,
        go=function(name)
            name=tostring(name or ""):match("^%s*(.-)%s*$")
            local root=LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
            local point=waypoints[name]
            if not root or not point then return false,"Waypoint not found: "..name end
            local origin=root.CFrame
            root.CFrame=point
            returnRoot,returnCFrame=root,origin
            clearCharacterVelocity(LocalPlayer.Character)
            lastSelectedWaypoint=name; waypointBox.Text=name
            return true,"Teleported to "..name
        end,
        back=function()
            local character=LocalPlayer.Character
            local root=character and character:FindFirstChild("HumanoidRootPart")
            if not root or root~=returnRoot or not returnCFrame then
                return false,"Teleport to a waypoint first"
            end
            root.CFrame=returnCFrame
            returnRoot,returnCFrame=nil,nil
            clearCharacterVelocity(character)
            return true,"Returned to your previous position"
        end,
        delete=function(name)
            name=tostring(name or ""):match("^%s*(.-)%s*$")
            if not waypoints[name] then return false,"Waypoint not found: "..name end
            waypoints[name]=nil; refreshWaypointDropdown(); return true,"Deleted waypoint "..name
        end,
        list=function()
            local names={}; for name in pairs(waypoints) do table.insert(names,name) end
            sortWaypointNames(names); return names
        end,
    }
    track(LocalPlayer.CharacterRemoving:Connect(function() returnRoot,returnCFrame=nil,nil end))

    local window=create("Frame",{Name="LucidWaypointWindow",Size=UDim2.fromOffset(220,184),
        Position=UDim2.new(0.5,-110,0.5,-92),BackgroundColor3=Color3.fromRGB(24,22,34),
        BorderSizePixel=0,Active=true,Draggable=true,Visible=false,Parent=screenGui})
    create("UICorner",{CornerRadius=UDim.new(0,8),Parent=window})
    create("TextLabel",{Size=UDim2.new(1,-44,0,30),Position=UDim2.fromOffset(9,0),
        BackgroundTransparency=1,Text="Waypoint Teleport",TextColor3=Color3.fromRGB(225,215,240),
        TextSize=12,Font=Enum.Font.GothamBold,TextXAlignment=Enum.TextXAlignment.Left,Parent=window})
    local close=create("TextButton",{Size=UDim2.fromOffset(24,24),Position=UDim2.new(1,-28,0,3),
        BorderSizePixel=0,BackgroundColor3=Color3.fromRGB(85,45,55),Text="×",
        TextColor3=Color3.new(1,1,1),TextSize=14,Parent=window})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=close})
    local search=styledBox(window,{Size=UDim2.new(1,-66,0,26),Position=UDim2.fromOffset(8,30),
        Text="",PlaceholderText="Search waypoints",ClearTextOnFocus=false})
    local back=create("TextButton",{Size=UDim2.fromOffset(46,26),Position=UDim2.new(1,-54,0,30),
        BackgroundColor3=Color3.fromRGB(54,46,76),BorderSizePixel=0,Text="Back",
        TextColor3=Color3.fromRGB(225,220,235),TextSize=11,Font=Enum.Font.GothamSemibold,Parent=window})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=back})
    back.Activated:Connect(function()
        local ok,message=state.waypointApi.back()
        if not ok then notifyLucid("Waypoint Teleport",message,Color3.fromRGB(230,90,105)) end
    end)
    local list=create("ScrollingFrame",{Size=UDim2.new(1,-16,1,-68),Position=UDim2.fromOffset(8,60),
        BackgroundTransparency=1,BorderSizePixel=0,ScrollBarThickness=3,
        CanvasSize=UDim2.new(),AutomaticCanvasSize=Enum.AutomaticSize.Y,Parent=window})
    create("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,4),Parent=list})

    local function refresh()
        for _,child in ipairs(list:GetChildren()) do
            if child:IsA("GuiObject") then child:Destroy() end
        end
        local names=state.waypointApi.list()
        local query=search.Text:match("^%s*(.-)%s*$"):lower()
        local shown=0
        for index,name in ipairs(names) do
            if not name:lower():find(query,1,true) then continue end
            shown+=1
            local row=create("Frame",{Size=UDim2.new(1,-5,0,26),BackgroundTransparency=1,LayoutOrder=index,Parent=list})
            local button=create("TextButton",{Size=UDim2.new(1,-30,0,26),
                BackgroundColor3=Color3.fromRGB(44,39,60),BorderSizePixel=0,
                Text=name,TextTruncate=Enum.TextTruncate.AtEnd,TextColor3=Color3.fromRGB(225,220,235),
                TextSize=11,Font=Enum.Font.Gotham,Parent=row})
            create("UICorner",{CornerRadius=UDim.new(0,5),Parent=button})
            state.addRenameButton(row,button,name,26,function(newName) return renameWaypoint(name,newName) end)
            button.Activated:Connect(function()
                local ok,message=state.waypointApi.go(name)
                if not ok then notifyLucid("Waypoint Teleport",message,Color3.fromRGB(230,90,105)) end
            end)
        end
        if shown==0 then
            create("TextLabel",{Size=UDim2.new(1,-5,0,26),BackgroundTransparency=1,
                Text=#names==0 and "No saved waypoints" or "No matching waypoints",
                TextColor3=Color3.fromRGB(175,160,190),TextSize=11,Font=Enum.Font.Gotham,Parent=list})
        end
    end
    local opened=false
    local function setOpen(value)
        opened=value
        window.Visible=value and not state.photoModeEnabled
        if value then refresh() else search:ReleaseFocus() end
    end
    state.waypointApi.refreshTeleportWindow=function()
        if opened then refresh() end
    end
    search:GetPropertyChangedSignal("Text"):Connect(function()
        list.CanvasPosition=Vector2.zero
        if opened then refresh() end
    end)
    actionButton("Waypoint Teleport Window",function() setOpen(not opened) end)
    close.Activated:Connect(function() setOpen(false) end)
    registerDetachableWindow(window,function() return true end,function() return opened end,function() end,setOpen)
    addCleanup(function() window:Destroy() end)
end

-- Lighting presets remain fully editable through the existing lighting values.
useCategory("Lighting")
sectionLabel("Comfort Presets", nextOrder())
do
    local saved={}
    local observers={}
    local enabled=false
    local writing=false
    local function enforce(object,property,value)
        if enabled and object.Parent and object[property]~=value then
            writing=true; object[property]=value; writing=false
        end
    end
    local function watch(object,values)
        if saved[object] then return end
        saved[object]={}
        for property,value in pairs(values) do
            saved[object][property]=object[property]
            table.insert(observers,object:GetPropertyChangedSignal(property):Connect(function()
                if writing or not enabled then return end
                -- Retain the game's latest requested value, including event tweens.
                if object[property]~=value then saved[object][property]=object[property] end
                enforce(object,property,value)
            end))
            enforce(object,property,value)
        end
    end
    local function restore()
        enabled=false; state.removeFogEnabled=false
        for _,connection in ipairs(observers) do connection:Disconnect() end
        table.clear(observers)
        for object,values in pairs(saved) do
            if object.Parent then
                -- This game's event snapshot can contain our suppressed zeros.
                -- Once the event ends, restore its documented normal atmosphere.
                local activeEvent=workspace:GetAttribute("ActiveEvent")
                if game.PlaceId==136070094363960 and object:IsA("Atmosphere")
                    and (activeEvent==nil or activeEvent=="") then
                    values.Density=0.437; values.Haze=1.46
                end
                for property,value in pairs(values) do pcall(function() object[property]=value end) end
            end
        end
        table.clear(saved)
    end
    createToggle("Remove Fog",nextOrder(),false,function(on)
        restore()
        enabled=on; state.removeFogEnabled=on
        if not on then return end
        watch(Lighting,{FogStart=100000,FogEnd=100000})
        for _,item in ipairs(Lighting:GetChildren()) do
            if item:IsA("Atmosphere") then watch(item,{Density=0,Haze=0}) end
        end
        table.insert(observers,Lighting.ChildAdded:Connect(function(item)
            if item:IsA("Atmosphere") then watch(item,{Density=0,Haze=0}) end
        end))
    end)
    addCleanup(restore)
end
if game.PlaceId==136070094363960 then
    -- Reuse the event protection's exact normal / fog-zero look even when
    -- no event is running. Existing profiles without this option keep the
    -- new default; explicitly saved on/off choices remain authoritative.
    state.wormAlwaysEventLightingEnabled=true
    createToggle("Lights Out Look (Always)",nextOrder(),true,function(on)
        state.wormAlwaysEventLightingEnabled=on
        if state.refreshWormEventProtection then state.refreshWormEventProtection() end
        if not on and not state.wormEventLightingActive and state.refreshFullbright then state.refreshFullbright() end
    end)
    create("TextLabel",{Size=UDim2.new(1,0,0,36),BackgroundTransparency=1,TextWrapped=true,
        Text="Default for this game: the same normal lighting / fog-zero look used during Lights Out, even between events.",
        TextColor3=Color3.fromRGB(160,150,185),TextSize=10,Font=Enum.Font.Gotham,LayoutOrder=nextOrder(),Parent=currentSection})
    state.wormCleanLightingEnabled=false
    createToggle("Clean Lighting (Always)",nextOrder(),false,function(on)
        state.wormCleanLightingEnabled=on
        if state.refreshWormEventProtection then state.refreshWormEventProtection() end
        if not on and state.refreshFullbright then state.refreshFullbright() end
    end)
    create("TextLabel",{Size=UDim2.new(1,0,0,44),BackgroundTransparency=1,TextWrapped=true,
        Text="Always clean, including between events: fog / haze / glare and visual effects zero. Save your profile to keep it enabled.",
        TextColor3=Color3.fromRGB(160,150,185),TextSize=10,Font=Enum.Font.Gotham,LayoutOrder=nextOrder(),Parent=currentSection})
end
local originalComfort = { Brightness=Lighting.Brightness, Exposure=Lighting.ExposureCompensation,
    Ambient=Lighting.Ambient, OutdoorAmbient=Lighting.OutdoorAmbient, ClockTime=Lighting.ClockTime }
local function setComfort(clock, brightness, exposure, ambient)
    Lighting.ClockTime=clock; Lighting.Brightness=brightness; Lighting.ExposureCompensation=exposure
    Lighting.Ambient=ambient; Lighting.OutdoorAmbient=ambient
end
local function applySavedComfortPreset()
    if state.wormEventLightingActive then return end
    if state.comfortPreset=="Migraine" then setComfort(0,1,-1,Color3.fromRGB(55,55,75))
    elseif state.comfortPreset=="Evening" then setComfort(19,1.5,-0.35,Color3.fromRGB(85,70,85))
    elseif state.comfortPreset=="Overcast" then setComfort(12,1,-0.5,Color3.fromRGB(90,90,95)) end
end
local function triggerMigraineComfort()
    state.comfortPreset="Migraine"; applySavedComfortPreset()
end
actionButton("Migraine Comfort", function(button)
    triggerMigraineComfort(); button.Text="Migraine Comfort applied"
end)
actionButton("Evening", function(button)
    state.comfortPreset="Evening"; applySavedComfortPreset(); button.Text="Evening applied"
end)
actionButton("Overcast", function(button)
    state.comfortPreset="Overcast"; applySavedComfortPreset(); button.Text="Overcast applied"
end)
actionButton("Restore Lighting", function()
    state.comfortPreset="None"
    for property, value in pairs(originalComfort) do Lighting[property] = value end
end)
createToggle("Lock Comfort Preset",nextOrder(),false,function(on)
    state.comfortLocked=on
    if on then applySavedComfortPreset() end
end)
local comfortLockElapsed=0
track(RunService.Heartbeat:Connect(function(dt)
    if not state.comfortLocked or state.comfortPreset=="None" then return end
    comfortLockElapsed=comfortLockElapsed+dt
    if comfortLockElapsed>=0.25 then comfortLockElapsed=0; applySavedComfortPreset() end
end))
state.initializeFullbright=function()
    sectionLabel("Visibility",nextOrder())
    local savedLighting=nil
    local savedBloom={}
    local savedColorCorrections={}
    local effectConnections={}
    local applying=false
    local targets={}
    local function luminance(color)
        return color.R*0.2126+color.G*0.7152+color.B*0.0722
    end
    local function liftColor(color,minimum)
        local current=luminance(color)
        if current>=minimum then return color end
        local amount=(minimum-current)/math.max(0.001,1-current)
        return color:Lerp(Color3.new(1,1,1),math.clamp(amount,0,0.42))
    end
    local function buildAdaptiveTargets()
        local source=savedLighting
        local ambientDarkness=1-math.clamp((luminance(source.Ambient)+luminance(source.OutdoorAmbient))*0.5,0,1)
        local exposureDarkness=math.clamp(-source.ExposureCompensation/2,0,1)
        local brightnessDarkness=1-math.clamp(source.Brightness/3,0,1)
        local darkness=math.clamp(ambientDarkness*0.45+exposureDarkness*0.3+brightnessDarkness*0.25,0,1)
        targets={
            Brightness=math.max(source.Brightness,1.35+darkness*0.55),
            ExposureCompensation=math.max(source.ExposureCompensation,0.08+darkness*0.32),
            Ambient=liftColor(source.Ambient,0.24+darkness*0.08),
            OutdoorAmbient=liftColor(source.OutdoorAmbient,0.28+darkness*0.08),
            EnvironmentDiffuseScale=math.max(source.EnvironmentDiffuseScale,0.3),
        }
    end
    local function suspendConflictingLocks()
        for _,name in ipairs({"Lock Comfort Preset","Lock Selected Night Time","Lock FogEnd","Disable Bright Effects"}) do
            local setter=toggleRegistry[name]
            if setter and activeFeatures[name] then setter(false) end
        end
    end
    local function processLightingEffect(item)
        if not state.fullbrightEnabled then return end
        if state.wormCleanLightingEnabled then return end
        if state.wormEventLightingActive and item.Name=="EventCC" then return end
        if (item:IsA("BloomEffect") or item:IsA("ColorCorrectionEffect")) and not effectConnections[item] then
            effectConnections[item]=track(item.Changed:Connect(function()
                if state.fullbrightEnabled then task.defer(processLightingEffect,item) end
            end))
        end
        if item:IsA("BloomEffect") then
            if savedBloom[item]==nil then savedBloom[item]=item.Enabled end
            if item.Enabled then item.Enabled=false end
        elseif item:IsA("ColorCorrectionEffect") then
            if not savedColorCorrections[item] then
                savedColorCorrections[item]={item.Brightness,item.Contrast}
            end
            local values=savedColorCorrections[item]
            -- Preserve saturation and tint, but prevent a strong darkness filter
            -- from cancelling the adaptive visibility lift.
            local brightness=math.max(values[1],-0.02)
            local contrast=math.min(values[2],0.12)
            if item.Brightness~=brightness then item.Brightness=brightness end
            if item.Contrast~=contrast then item.Contrast=contrast end
        end
    end
    local function enforceLightingProperty(property)
        if not state.fullbrightEnabled or applying then return end
        if state.wormEventLightingActive and (property=="Brightness" or property=="Ambient" or property=="OutdoorAmbient"
            or (state.wormCleanLightingEnabled and property=="ExposureCompensation")) then return end
        local target=targets[property]
        if target==nil then return end
        applying=true
        pcall(function() if Lighting[property]~=target then Lighting[property]=target end end)
        applying=false
    end
    local function applyFullbright()
        if not state.fullbrightEnabled then return end
        applying=true
        for property,target in pairs(targets) do
            if not state.wormEventLightingActive or (property~="Brightness" and property~="Ambient" and property~="OutdoorAmbient"
                and not (state.wormCleanLightingEnabled and property=="ExposureCompensation")) then
                pcall(function() if Lighting[property]~=target then Lighting[property]=target end end)
            end
        end
        applying=false
        for _,item in ipairs(Lighting:GetDescendants()) do processLightingEffect(item) end
    end
    local function restoreFullbright()
        if savedLighting then
            for property,value in pairs(savedLighting) do pcall(function() Lighting[property]=value end) end
            savedLighting=nil
        end
        for effect,enabled in pairs(savedBloom) do
            if effect and effect.Parent then pcall(function() effect.Enabled=enabled end) end
        end
        table.clear(savedBloom)
        for effect,values in pairs(savedColorCorrections) do
            if effect and effect.Parent then pcall(function()
                effect.Brightness=values[1]; effect.Contrast=values[2]
            end) end
        end
        table.clear(savedColorCorrections)
    end
    createToggle("Fullbright",nextOrder(),false,function(on)
        state.fullbrightEnabled=on
        if on then
            suspendConflictingLocks()
            if not savedLighting then
                savedLighting={Brightness=Lighting.Brightness,ExposureCompensation=Lighting.ExposureCompensation,
                    Ambient=Lighting.Ambient,OutdoorAmbient=Lighting.OutdoorAmbient,
                    EnvironmentDiffuseScale=Lighting.EnvironmentDiffuseScale}
                if state.getWormLightingOriginal then
                    for property in pairs(savedLighting) do
                        savedLighting[property]=state.getWormLightingOriginal(Lighting,property)
                    end
                end
            end
            buildAdaptiveTargets()
            applyFullbright()
        else restoreFullbright() end
    end)
    track(Lighting.Changed:Connect(enforceLightingProperty))
    track(Lighting.DescendantAdded:Connect(function(item)
        if state.fullbrightEnabled then task.defer(processLightingEffect,item) end
    end))
    state.refreshFullbright=applyFullbright
    addCleanup(function() state.fullbrightEnabled=false; restoreFullbright(); state.refreshFullbright=nil end)
end
state.initializeFullbright()
do
    local enabled=false
    local camera
    local observed={}
    local lightingConnections,cameraConnections={},{}
    local function disconnectAll(list)
        for _,connection in ipairs(list) do connection:Disconnect() end
        table.clear(list)
    end
    local function effectProperty(object)
        if object==Lighting then return "ExposureCompensation" end
        local parent=object.Parent
        if not parent or (parent~=Lighting and parent~=camera) then return end
        if object:IsA("BloomEffect") or object:IsA("SunRaysEffect") then return "Intensity" end
        if object:IsA("ColorCorrectionEffect") then return "Brightness" end
        if parent==Lighting and object:IsA("Atmosphere") then return "Glare" end
    end
    local function originalValue(object,record)
        local current=object[record.property]
        return current==record.applied and record.original or current
    end
    local function release(object)
        local record=observed[object]
        if not record then return end
        observed[object]=nil
        record.connection:Disconnect()
        pcall(function()
            local value=originalValue(object,record)
            if object[record.property]~=value then object[record.property]=value end
        end)
    end
    local function refreshObject(object)
        local property=enabled and effectProperty(object)
        if not property or (state.ownsWormLightingProperty and state.ownsWormLightingProperty(object,property)) then
            release(object)
            return
        end
        if observed[object] then return end
        local record={property=property}
        observed[object]=record
        local function apply()
            if observed[object]~=record then return end
            local value=object[property]
            if value==record.applied then return end
            record.original=value
            record.applied=math.min(value,0)
            if value~=record.applied then object[property]=record.applied end
        end
        record.connection=object:GetPropertyChangedSignal(property):Connect(apply)
        apply()
    end
    local function watchContainer(container,connections)
        table.insert(connections,container.ChildAdded:Connect(function(object) task.defer(refreshObject,object) end))
        table.insert(connections,container.ChildRemoved:Connect(refreshObject))
        for _,object in ipairs(container:GetChildren()) do refreshObject(object) end
    end
    local function refreshCamera()
        disconnectAll(cameraConnections)
        camera=workspace.CurrentCamera
        for object in pairs(observed) do refreshObject(object) end
        if camera then watchContainer(camera,cameraConnections) end
    end
    local function stop()
        enabled=false
        disconnectAll(lightingConnections)
        disconnectAll(cameraConnections)
        for object in pairs(observed) do release(object) end
        camera=nil
    end
    state.releaseBrightEffect=release
    state.refreshBrightEffect=refreshObject
    state.refreshBrightEffects=function()
        if not enabled then return end
        refreshObject(Lighting)
        for _,object in ipairs(Lighting:GetChildren()) do refreshObject(object) end
    end
    state.getUnclampedExposure=function()
        local record=observed[Lighting]
        return record and originalValue(Lighting,record) or Lighting.ExposureCompensation
    end
    createToggle("Disable Bright Effects",nextOrder(),false,function(on)
        if enabled==on then return end
        if not on then stop(); return end
        if state.fullbrightEnabled and toggleRegistry.Fullbright then toggleRegistry.Fullbright(false,true) end
        enabled=true
        refreshObject(Lighting)
        watchContainer(Lighting,lightingConnections)
        table.insert(lightingConnections,workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(refreshCamera))
        refreshCamera()
    end)
    addCleanup(function()
        stop()
        state.releaseBrightEffect=nil; state.refreshBrightEffect=nil; state.refreshBrightEffects=nil
        state.getUnclampedExposure=nil
    end)
end

-- Marketplace emote browser. Roblox's catalog API identifies emote
-- animations as asset type 61; only currently on-sale results are requested.
useCategory("Emotes")
state.emoteModuleTabs={root=currentSection}
state.emoteModuleTabs.row=rowFrame(nextOrder(),30)
local emoteTabNames={"All","Favs","Player","Custom","States","Presets"}
for index,name in ipairs(emoteTabNames) do
    local button=create("TextButton",{Size=UDim2.new(0.158,0,0,28),Position=UDim2.new((index-1)*0.168,0,0,0),
        BackgroundColor3=index==1 and Color3.fromRGB(78,55,135) or Color3.fromRGB(48,43,65),BorderSizePixel=0,
        Text=name,TextColor3=Color3.fromRGB(235,230,245),TextSize=10,Font=Enum.Font.GothamSemibold,Parent=state.emoteModuleTabs.row})
    create("UICorner",{CornerRadius=UDim.new(0,6),Parent=button}); state.emoteModuleTabs[name.."Button"]=button
end
do
    local row=state.emoteModuleTabs.row
    local function reflowTabs()
        local width=row.AbsoluteSize.X/panelLayoutScale(row)
        if width<=0 then return end
        local columns=width<260 and 3 or 6
        local rows=math.ceil(#emoteTabNames/columns)
        row.Size=UDim2.new(1,0,0,rows*32-2)
        for index,name in ipairs(emoteTabNames) do
            local column=(index-1)%columns
            local line=math.floor((index-1)/columns)
            local button=state.emoteModuleTabs[name.."Button"]
            button.Size=UDim2.new(1/columns,-4,0,28)
            button.Position=UDim2.new(column/columns,2,0,line*32)
        end
    end
    track(row:GetPropertyChangedSignal("AbsoluteSize"):Connect(reflowTabs))
    reflowTabs()
end
state.emoteModuleTabs.mainButton=state.emoteModuleTabs.AllButton
state.emoteModuleTabs.favoritesButton=state.emoteModuleTabs.FavsButton
state.emoteModuleTabs.main=create("Frame",{Size=UDim2.new(1,0,0,0),AutomaticSize=Enum.AutomaticSize.Y,
    BackgroundTransparency=1,Visible=true,LayoutOrder=nextOrder(),Parent=state.emoteModuleTabs.root})
state.emoteModuleTabs.favorites=create("Frame",{Size=UDim2.new(1,0,0,0),AutomaticSize=Enum.AutomaticSize.Y,
    BackgroundTransparency=1,Visible=false,LayoutOrder=nextOrder(),Parent=state.emoteModuleTabs.root})
for _,name in ipairs({"player","custom","states","presets","legacy"}) do
    state.emoteModuleTabs[name]=create("Frame",{Size=UDim2.new(1,0,0,0),AutomaticSize=Enum.AutomaticSize.Y,
        BackgroundTransparency=1,Visible=false,LayoutOrder=nextOrder(),Parent=state.emoteModuleTabs.root})
end
state.emoteModuleTabs.new=state.emoteModuleTabs.legacy
create("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,6),Parent=state.emoteModuleTabs.main})
create("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,6),Parent=state.emoteModuleTabs.favorites})
for _,name in ipairs({"player","custom","states","presets","legacy"}) do create("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,6),Parent=state.emoteModuleTabs[name]}) end
state.emoteModuleTabs.set=function(tab)
    if state.closeEmoteContextMenu then state.closeEmoteContextMenu() end
    state.emoteModuleTabs.active=tab
    state.emoteModuleTabs.main.Visible=tab=="All"; state.emoteModuleTabs.favorites.Visible=tab=="Favs"
    state.emoteModuleTabs.player.Visible=tab=="Player"
    state.emoteModuleTabs.custom.Visible=tab=="Custom"; state.emoteModuleTabs.states.Visible=tab=="States"
    state.emoteModuleTabs.presets.Visible=tab=="Presets"; state.emoteModuleTabs.legacy.Visible=tab=="Legacy"
    for _,name in ipairs(emoteTabNames) do state.emoteModuleTabs[name.."Button"].BackgroundColor3=tab==name and Color3.fromRGB(78,55,135) or Color3.fromRGB(48,43,65) end
    if state.updateEmoteResultsHeight then task.defer(state.updateEmoteResultsHeight) end
end
state.emoteModuleTabs.mainButton.MouseButton1Click:Connect(function()
    if state.emoteModuleTabs.showMain then state.emoteModuleTabs.showMain(true) else state.emoteModuleTabs.set("All") end
end)
state.emoteModuleTabs.CustomButton.MouseButton1Click:Connect(function() state.emoteModuleTabs.set("Custom") end)
state.emoteModuleTabs.StatesButton.MouseButton1Click:Connect(function() state.emoteModuleTabs.set("States") end)
state.emoteModuleTabs.PresetsButton.MouseButton1Click:Connect(function() state.emoteModuleTabs.set("Presets") end)
currentSection=state.emoteModuleTabs.main
sectionLabel("Marketplace Emote Browser", nextOrder())
local EMOTE_FAVORITES_PATH="LucidPanel/emote_favorites.json"
local function emoteFavoriteKey(id)
    if type(id)=="number" and id>0 and id<math.huge and id%1==0 then
        return string.format("%.0f",id)
    end
    local text=tostring(id):match("^%s*(.-)%s*$")
    local digits=text:match("^(%d+)$") or text:lower():match("^rbxassetid://(%d+)$")
        or text:lower():match("^https?://www%.roblox%.com/asset/?%?id=(%d+)$")
    if digits then return (digits:gsub("^0+(%d)","%1")) end
    local number=tonumber(text)
    if number and number>0 and number<=9007199254740991 and number%1==0 then
        return string.format("%.0f",number)
    end
    return text
end
local function mergeEmoteFavoriteRecords(destination,source)
    local changed=false
    for id,item in pairs(source) do
        if type(item)=="table" then
            local key=emoteFavoriteKey(item.id or id)
            local existing=destination[key]
            if not existing then
                local copy=table.clone(item)
                copy.id=key
                destination[key]=copy
                changed=true
            else
                local lastUsed=tonumber(item.lastUsed)
                if lastUsed and lastUsed>(tonumber(existing.lastUsed) or 0) then
                    existing.lastUsed=lastUsed; changed=true
                end
            end
        end
    end
    return changed
end
local function saveGlobalEmoteFavorites()
    if not writefile then return false end
    pcall(function()
        if makefolder and (not isfolder or not isfolder("LucidPanel")) then makefolder("LucidPanel") end
    end)
    local payload={version=4,favorites=state.emoteFavorites or {},aliases=state.emoteAliases or {},
        collections=state.emoteCollections or {},
        history=state.emoteHistory or {},playlists=state.emotePlaylists or {},speeds=state.emoteSpeeds or {},
        recentSyncPlayers=state.emoteRecentSyncPlayers or {},lastEmote=state.emoteLast,searchCache=state.emoteSearchCache or {},
        customs=state.emoteCustoms or {},customSpeed=state.customEmoteSpeed,stateAnimations=state.emoteStateAnimations or {},
        stateSpeeds=state.emoteStateSpeeds or {},statePresets=state.emoteStatePresets or {}}
    local encodedOk,encoded=pcall(function() return HttpService:JSONEncode(payload) end)
    return encodedOk and pcall(writefile,EMOTE_FAVORITES_PATH,encoded)
end
local function loadGlobalEmoteFavorites()
    if not readfile or (isfile and not isfile(EMOTE_FAVORITES_PATH)) then return end
    local ok,decoded=pcall(function() return HttpService:JSONDecode(readfile(EMOTE_FAVORITES_PATH)) end)
    if ok and type(decoded)=="table" then
        if type(decoded.favorites)=="table" then
            mergeEmoteFavoriteRecords(state.emoteFavorites,decoded.favorites)
            state.emoteAliases=type(decoded.aliases)=="table" and decoded.aliases or {}
            state.emoteHistory=type(decoded.history)=="table" and decoded.history or {}
            state.emotePlaylists=type(decoded.playlists)=="table" and decoded.playlists or {}
            state.emoteCollections=type(decoded.collections)=="table" and decoded.collections or {}
            state.emoteSpeeds=type(decoded.speeds)=="table" and decoded.speeds or {}
            state.emoteRecentSyncPlayers=type(decoded.recentSyncPlayers)=="table" and decoded.recentSyncPlayers or {}
            state.emoteLast=type(decoded.lastEmote)=="table" and decoded.lastEmote or nil
            state.emoteSearchCache=type(decoded.searchCache)=="table" and decoded.searchCache or {}
            state.emoteCustoms=type(decoded.customs)=="table" and decoded.customs or {}
            state.customEmoteSpeed=math.clamp(tonumber(decoded.customSpeed) or state.customEmoteSpeed,0,15)
            state.emoteStateAnimations=type(decoded.stateAnimations)=="table" and decoded.stateAnimations or state.emoteStateAnimations
            state.emoteStateSpeeds=type(decoded.stateSpeeds)=="table" and decoded.stateSpeeds or state.emoteStateSpeeds
            state.emoteStatePresets=type(decoded.statePresets)=="table" and decoded.statePresets or {}
        else
            -- Version 1 stored the favorites table directly.
            mergeEmoteFavoriteRecords(state.emoteFavorites,decoded)
        end
    end
end
local function mergeLegacyEmoteFavorites(legacyFavorites)
    if type(legacyFavorites)~="table" then return end
    if mergeEmoteFavoriteRecords(state.emoteFavorites,legacyFavorites) then
        state.refreshAssetEmoteFavoriteViews()
        saveGlobalEmoteFavorites()
    end
end
loadGlobalEmoteFavorites()
state.initializeCustomKeyframeEngine=function()
    local animationBinding="LucidCustomKeyframes"
    local rigBinding="LucidLocalReanimationRig"
    local activeMotors={}
    local hiddenOriginals={}
    local reanimationRig,reanimationCharacter
    local active=false
    local buildGeneration=0
    local function stopAnimation()
        active=false; RunService:UnbindFromRenderStep(animationBinding)
        for motor in pairs(activeMotors) do
            if motor and motor.Parent then pcall(function() motor.Transform=CFrame.new() end) end
        end
        table.clear(activeMotors)
    end
    local function restoreOriginalVisibility()
        for part,transparency in pairs(hiddenOriginals) do
            if part and part.Parent then pcall(function() part.LocalTransparencyModifier=transparency end) end
        end
        table.clear(hiddenOriginals)
    end
    local function destroyRig()
        buildGeneration+=1
        stopAnimation(); RunService:UnbindFromRenderStep(rigBinding)
        if reanimationRig then pcall(function() reanimationRig:Destroy() end) end
        reanimationRig=nil; reanimationCharacter=nil
        restoreOriginalVisibility()
    end
    local function createRig(character)
        destroyRig()
        if not state.customReanimationEnabled then return false,"Local reanimation was cancelled" end
        character=character or LocalPlayer.Character
        if not character or not character.Parent then return false,"Character is not loaded" end
        local originalRoot=character:FindFirstChild("HumanoidRootPart") or character:WaitForChild("HumanoidRootPart",3)
        local originalHumanoid=character:FindFirstChildOfClass("Humanoid") or character:WaitForChild("Humanoid",3)
        if not originalRoot or not originalRoot:IsA("BasePart") then return false,"HumanoidRootPart is missing" end
        if not originalHumanoid or originalHumanoid.Health<=0 then return false,"Humanoid is unavailable or dead" end
        local oldArchivable=character.Archivable
        character.Archivable=true
        local cloned,cloneResult=pcall(function() return character:Clone() end)
        character.Archivable=oldArchivable
        if not cloned or not cloneResult then return false,"Character clone failed: "..tostring(cloneResult) end
        local rig=cloneResult
        local cloneRoot=rig:FindFirstChild("HumanoidRootPart")
        local cloneHumanoid=rig:FindFirstChildOfClass("Humanoid")
        if not cloneRoot or not cloneHumanoid then rig:Destroy(); return false,"Clone validation failed: root or humanoid missing" end
        local motorCount,accessoryCount=0,0
        for _,item in ipairs(rig:GetDescendants()) do
            if item:IsA("Motor6D") and item.Part1 then motorCount+=1
            elseif item:IsA("Accessory") then accessoryCount+=1
            elseif item:IsA("Script") or item:IsA("LocalScript") or item:IsA("Animator")
                or item:IsA("Tool") or item:IsA("ForceField") then item:Destroy()
            elseif item:IsA("BasePart") then
                item.CanCollide=false; item.CanTouch=false; item.CanQuery=false; item.Massless=true
                item.Anchored=false
            end
        end
        if motorCount<1 then rig:Destroy(); return false,"Clone validation failed: no Motor6D joints" end
        rig.Name="LucidReanimationRig"
        cloneRoot.Anchored=true; cloneRoot.Transparency=1
        pcall(function()
            cloneHumanoid.AutoRotate=false
            cloneHumanoid.PlatformStand=true
            cloneHumanoid.DisplayDistanceType=Enum.HumanoidDisplayDistanceType.None
            cloneHumanoid.BreakJointsOnDeath=false
        end)
        local positioned,positionError=pcall(function() rig:PivotTo(character:GetPivot()) end)
        if not positioned then rig:Destroy(); return false,"Clone positioning failed: "..tostring(positionError) end
        rig.Parent=workspace
        reanimationRig=rig; reanimationCharacter=character
        for _,item in ipairs(character:GetDescendants()) do
            if item:IsA("BasePart") and not item:FindFirstAncestorOfClass("Tool") then
                hiddenOriginals[item]=item.LocalTransparencyModifier
                item.LocalTransparencyModifier=1
            end
        end
        local generation=buildGeneration
        RunService:BindToRenderStep(rigBinding,Enum.RenderPriority.Character.Value,function()
            if generation~=buildGeneration then return end
            if not state.customReanimationEnabled or reanimationRig~=rig or not rig.Parent
                or reanimationCharacter~=character or not character.Parent or not originalRoot.Parent then
                task.defer(function() if generation==buildGeneration then destroyRig() end end); return
            end
            cloneRoot.CFrame=originalRoot.CFrame
            cloneRoot.AssemblyLinearVelocity=Vector3.zero; cloneRoot.AssemblyAngularVelocity=Vector3.zero
            for part in pairs(hiddenOriginals) do
                if part and part.Parent then part.LocalTransparencyModifier=1 end
            end
        end)
        local status="Ready — clone rig: "..motorCount.." joints, "..accessoryCount.." accessories"
        state.customReanimationStatus=status
        return true,status
    end
    local function play(sequence,speedProvider,reverseProvider)
        stopAnimation()
        if not state.customReanimationEnabled then return false,"Enable Local Reanimation first" end
        local frames=sequence and sequence.KeyframeSequence
        if type(frames)~="table" or #frames<1 then return false,"No keyframes found" end
        table.sort(frames,function(a,b) return a.Time<b.Time end)
        local rig=reanimationRig
        if not rig or not rig.Parent then return false,"Reanimation rig is not ready — toggle it off and on" end
        local motorsByPart={}
        for _,item in ipairs(rig:GetDescendants()) do
            if item:IsA("Motor6D") and item.Part1 then motorsByPart[item.Part1.Name]=item end
        end
        local matchedMotors=0
        for partName in pairs(frames[1].Data or {}) do
            if motorsByPart[partName] then matchedMotors+=1 end
        end
        if matchedMotors<1 then return false,"No animation joints match this avatar — an R15 character is required" end
        local duration=math.max(tonumber(frames[#frames].Time) or 0,0.001)
        local position=reverseProvider and reverseProvider() and duration or 0
        active=true
        RunService:BindToRenderStep(animationBinding,Enum.RenderPriority.Character.Value+1,function(dt)
            if not active or reanimationRig~=rig or not rig.Parent then stopAnimation(); return end
            local speed=math.clamp(tonumber(speedProvider()) or 1,0,15)
            local direction=reverseProvider and reverseProvider() and -1 or 1
            position=(position+dt*speed*direction)%duration
            local elapsed=position
            local low,high=frames[1],frames[#frames]
            local left,right=1,#frames
            while left<=right do
                local middle=math.floor((left+right)/2)
                if frames[middle].Time<=elapsed then low=frames[middle]; left=middle+1
                else high=frames[middle]; right=middle-1 end
            end
            local span=math.max((high.Time or elapsed)-(low.Time or elapsed),0.0001)
            local alpha=math.clamp((elapsed-(low.Time or 0))/span,0,1)
            local lowData,highData=low.Data or {},high.Data or low.Data or {}
            for partName,from in pairs(lowData) do
                local motor=motorsByPart[partName]
                if motor and typeof(from)=="CFrame" then
                    local target=typeof(highData[partName])=="CFrame" and highData[partName] or from
                    motor.Transform=from:Lerp(target,alpha); activeMotors[motor]=true
                end
            end
        end)
        return true,"Custom animation playing — "..matchedMotors.." joints"
    end
    local function setReanimation(value)
        state.customReanimationEnabled=value==true
        if not state.customReanimationEnabled then
            destroyRig(); state.customReanimationStatus="Local reanimation disabled"
            return true,state.customReanimationStatus
        end
        local ok,message=createRig(LocalPlayer.Character)
        if not ok then
            state.customReanimationEnabled=false; destroyRig()
            state.customReanimationStatus="FAILED — "..tostring(message)
            return false,state.customReanimationStatus
        end
        return true,message
    end
    track(LocalPlayer.CharacterAdded:Connect(function(character)
        if state.customReanimationEnabled then
            task.delay(0.5,function()
                if state.customReanimationEnabled and LocalPlayer.Character==character then createRig(character) end
            end)
        end
    end))
    track(LocalPlayer.CharacterAppearanceLoaded:Connect(function(character)
        if state.customReanimationEnabled and LocalPlayer.Character==character then task.defer(createRig,character) end
    end))
    state.customKeyframeApi={play=play,stop=stopAnimation,setReanimation=setReanimation,
        isReanimation=function() return state.customReanimationEnabled end,
        getRig=function() return reanimationRig end,
        getStatus=function() return state.customReanimationStatus end}
    addCleanup(function() setReanimation(false) end)
end
state.decodeCustomKeyframeCode=function(source)
    source=tostring(source or "")
    if #source<10 or #source>1000000 then return nil,"Keyframe code must be between 10 bytes and 1 MB" end
    local lowered=source:lower()
    for _,word in ipairs({"function","while","repeat","require","loadstring","getgenv","getfenv","game","workspace","task","coroutine","debug","http"}) do
        if lowered:find("%f[%a]"..word.."%f[^%a]") then return nil,"Blocked token in keyframe code: "..word end
    end
    if type(loadstring)~="function" or type(setfenv)~="function" then return nil,"Executor lacks sandboxed loadstring support" end
    local chunk,compileError=loadstring(source,"LucidCustomKeyframe")
    if not chunk then return nil,"Compile error: "..tostring(compileError) end
    setfenv(chunk,{CFrame=CFrame})
    local ok,result=pcall(chunk)
    if not ok or type(result)~="table" then
        return nil,ok and "Code must return a keyframe table" or tostring(result)
    end
    if type(result.KeyframeSequence)~="table" then
        for embeddedName,frames in pairs(result) do
            if type(frames)=="table" and type(frames[1])=="table"
                and type(frames[1].Time)=="number" and type(frames[1].Data)=="table" then
                result={KeyframeSequence=frames,EmbeddedName=tostring(embeddedName)}
                break
            end
        end
    end
    if type(result.KeyframeSequence)~="table" then
        return nil,"Expected KeyframeSequence or a named keyframe list"
    end
    if #result.KeyframeSequence<1 or #result.KeyframeSequence>5000 then return nil,"Keyframe count must be between 1 and 5000" end
    for _,frame in ipairs(result.KeyframeSequence) do
        if type(frame)~="table" or type(frame.Time)~="number" or type(frame.Data)~="table" then return nil,"Invalid keyframe structure" end
        for _,pose in pairs(frame.Data) do if typeof(pose)~="CFrame" then return nil,"Keyframe poses must be CFrames" end end
    end
    return result
end
state.initializeCustomKeyframeEngine()
local stopEmote
local emoteSearchRow=rowFrame(nextOrder(),30)
local emoteSearchBox=styledBox(emoteSearchRow,{Size=UDim2.new(1,-72,0,26),Text="",PlaceholderText="Search on-sale emotes..."})
local emoteSearchButton=create("TextButton",{Size=UDim2.new(0,64,0,26),Position=UDim2.new(1,-64,0,0),
    BackgroundColor3=Color3.fromRGB(75,50,160),BorderSizePixel=0,Text="Search",TextColor3=Color3.new(1,1,1),
    TextSize=10,Font=Enum.Font.GothamSemibold,Parent=emoteSearchRow})
create("UICorner",{CornerRadius=UDim.new(0,6),Parent=emoteSearchButton})
local mainStopRow=rowFrame(nextOrder(),30)
local stopEmoteButton=create("TextButton",{Size=UDim2.new(0,76,0,26),Position=UDim2.new(0.5,-38,0,0),
    BackgroundColor3=Color3.fromRGB(85,48,62),BorderSizePixel=0,Text="Stop Emote",
    TextColor3=Color3.fromRGB(235,230,245),TextSize=11,Font=Enum.Font.GothamSemibold,Parent=mainStopRow})
create("UICorner",{CornerRadius=UDim.new(0,6),Parent=stopEmoteButton})
stopEmoteButton.MouseButton1Click:Connect(function() if stopEmote then stopEmote() end end)
local emoteSpeedRow=rowFrame(nextOrder(),28)
create("TextLabel",{Size=UDim2.new(1,-78,1,0),BackgroundTransparency=1,Text="Playback speed (0.1-5)",
    TextColor3=Color3.fromRGB(195,185,215),TextSize=11,Font=Enum.Font.Gotham,
    TextXAlignment=Enum.TextXAlignment.Left,Parent=emoteSpeedRow})
local emoteSpeedBox=styledBox(emoteSpeedRow,{Size=UDim2.new(0,70,0,24),Position=UDim2.new(1,-70,0.5,-12),Text="1"})
local emoteSpeed=state.emoteSpeed
local emoteTrack=nil
local emoteAnimation=nil
local currentEmoteName=nil
local emoteResumeBusy=false
local emoteSyncPlayer=nil
local emoteSyncActive=false
local emoteSyncAnimationId=nil
local emoteSyncElapsed=0
local emoteSyncMissingSince=nil
createToggle("Keep Emote While Moving",nextOrder(),true,function(on)
    state.keepEmoteMoving=on
end)
state.emoteSpeedViews={}
state.emoteReverseViews={}
state.emoteSpeedStep=function(value)
    local number=tonumber(value) or 1
    if number~=number then number=1 end
    return math.floor(math.clamp(number,0,15)*2+0.5)/2
end
state.setEmotePlaybackSpeed=function(value,announce,previousValue)
    local oldSpeed=previousValue==nil and emoteSpeed or previousValue
    emoteSpeed=math.clamp(tonumber(value) or emoteSpeed,0,15)
    state.emoteSpeed=emoteSpeed
    emoteSpeedBox.Text=tostring(emoteSpeed)
    for _,refresh in ipairs(state.emoteSpeedViews) do refresh(emoteSpeed) end
    if emoteTrack then pcall(function()
        local customDirection=tonumber(state.customPlaybackDirection)
        local direction=customDirection or tonumber(state.normalEmoteDirection) or 1
        local speed=customDirection and (tonumber(state.customEmoteSpeed) or emoteSpeed) or emoteSpeed
        emoteTrack:AdjustSpeed(direction<0 and -speed or speed)
    end) end
    if announce and oldSpeed~=emoteSpeed then
        notifyLucid("Animation Speed",tostring(oldSpeed).." → "..tostring(emoteSpeed),Color3.fromRGB(75,210,120))
    end
end
emoteSpeedBox.FocusLost:Connect(function()
    state.setEmotePlaybackSpeed(emoteSpeedBox.Text,true)
end)
local emoteStatus
do
    local statusRow=rowFrame(nextOrder(),22)
    emoteStatus=create("TextLabel",{Size=UDim2.new(1,0,1,0),BackgroundTransparency=1,
        Text="Search to load emotes",TextColor3=Color3.fromRGB(160,150,180),TextSize=10,
        Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,Parent=statusRow})
    local favorite=create("TextButton",{Name="FavoriteCurrentEmote",Size=UDim2.new(0,22,1,0),
        BackgroundTransparency=1,Text="☆",TextSize=16,Font=Enum.Font.GothamBold,Visible=false,Parent=statusRow})
    local function currentPlayingItem()
        if emoteSyncActive or not emoteTrack or not emoteTrack.IsPlaying then return end
        local status=emoteStatus.Text
        if status:match("^Playing") or status:match("^Reversed:") then return state.emoteCurrent end
    end
    table.insert(state.emoteSpeedViews,function(speed)
        if currentPlayingItem() then
            emoteStatus.Text=emoteStatus.Text:gsub("  |  [%d%.]+x$","  |  "..string.format("%.1fx",speed))
        end
    end)
    state.refreshPlayingEmoteFavorite=function()
        local item=currentPlayingItem()
        local isFavorite=item and state.emoteFavorites[emoteFavoriteKey(item.id)]~=nil
        favorite.Visible=item~=nil
        emoteStatus.Size=UDim2.new(1,item and -26 or 0,1,0)
        local scale=panelLayoutScale(emoteStatus)
        local rightEdge=math.max(0,statusRow.AbsoluteSize.X/scale-22)
        favorite.Position=UDim2.fromOffset(math.min(emoteStatus.TextBounds.X/scale+4,rightEdge),0)
        favorite.Text=isFavorite and "★" or "☆"
        favorite.TextColor3=isFavorite and Color3.fromRGB(255,215,55) or Color3.fromRGB(155,145,175)
    end
    for _,property in ipairs({"Text","TextBounds"}) do
        track(emoteStatus:GetPropertyChangedSignal(property):Connect(state.refreshPlayingEmoteFavorite))
    end
    track(statusRow:GetPropertyChangedSignal("AbsoluteSize"):Connect(state.refreshPlayingEmoteFavorite))
    local stoppedConnection
    state.watchPlayingEmoteFavorite=function(playingTrack)
        if stoppedConnection then stoppedConnection:Disconnect(); stoppedConnection=nil end
        if playingTrack then
            stoppedConnection=playingTrack.Stopped:Connect(state.refreshPlayingEmoteFavorite)
        end
        state.refreshPlayingEmoteFavorite()
    end
    addCleanup(function()
        if stoppedConnection then stoppedConnection:Disconnect() end
    end)
    favorite.Activated:Connect(function()
        local item=currentPlayingItem()
        if item then state.toggleAssetEmoteFavorite(item.id,item.name) end
    end)
end
local emoteTabRow=rowFrame(nextOrder(),28)
local browseEmotesButton=create("TextButton",{Size=UDim2.new(0.49,0,0,26),BackgroundColor3=Color3.fromRGB(78,55,135),
    BorderSizePixel=0,Text="Browse",TextColor3=Color3.new(1,1,1),TextSize=11,Font=Enum.Font.GothamSemibold,Parent=emoteTabRow})
local favoriteEmotesButton=create("TextButton",{Size=UDim2.new(0.49,0,0,26),Position=UDim2.new(0.51,0,0,0),
    BackgroundColor3=Color3.fromRGB(48,43,65),BorderSizePixel=0,Text="Favorites",
    TextColor3=Color3.fromRGB(225,215,235),TextSize=11,Font=Enum.Font.GothamSemibold,Parent=emoteTabRow})
create("UICorner",{CornerRadius=UDim.new(0,5),Parent=browseEmotesButton}); create("UICorner",{CornerRadius=UDim.new(0,5),Parent=favoriteEmotesButton})
emoteTabRow.Visible=false
local mainFavoriteSearchRow=rowFrame(nextOrder(),30)
mainFavoriteSearchRow.Parent=state.emoteModuleTabs.favorites
mainFavoriteSearchRow.Visible=false
local mainFavoriteSearchBox=styledBox(mainFavoriteSearchRow,{Size=UDim2.new(1,-72,0,26),Text="",PlaceholderText="Search favorite emotes/aliases..."})
local mainFavoriteSearchButton=create("TextButton",{Size=UDim2.new(0,64,0,26),Position=UDim2.new(1,-64,0,0),
    BackgroundColor3=Color3.fromRGB(75,50,160),BorderSizePixel=0,Text="Search",TextColor3=Color3.new(1,1,1),
    TextSize=10,Font=Enum.Font.GothamSemibold,Parent=mainFavoriteSearchRow})
create("UICorner",{CornerRadius=UDim.new(0,6),Parent=mainFavoriteSearchButton})
local emoteRowHeight,emoteRowGap=30,4
local emoteResults=create("ScrollingFrame",{Size=UDim2.new(1,0,0,emoteRowHeight*5+emoteRowGap*4),CanvasSize=UDim2.new(),
    BackgroundColor3=Color3.fromRGB(29,27,39),
    BackgroundTransparency=0.2,BorderSizePixel=0,ScrollBarThickness=3,ScrollingDirection=Enum.ScrollingDirection.Y,
    VerticalScrollBarInset=Enum.ScrollBarInset.Always,LayoutOrder=nextOrder(),Parent=currentSection})
create("UICorner",{CornerRadius=UDim.new(0,6),Parent=emoteResults})
local emoteResultLayout=create("UIListLayout",{
    SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,emoteRowGap),Parent=emoteResults})
do
    local hovered=false
    local pointer
    local lastScroll=0
    local snapQueued=false
    local settleDelay=0.12
    local emoteScrollAction="LucidEmoteTwoRowScroll"
    local function scrollLimits()
        local stride=(emoteRowHeight+emoteRowGap)*panelLayoutScale(emoteResults)
        local maximum=math.max(0,emoteResults.AbsoluteCanvasSize.Y-emoteResults.AbsoluteWindowSize.Y)
        return stride,maximum
    end
    local function scrollTo(target)
        if math.abs(target-emoteResults.CanvasPosition.Y)<=0.25 then return false end
        emoteResults.CanvasPosition=Vector2.new(0,target)
        return true
    end
    local function snapWhenSettled()
        if not screenGui.Parent or not emoteResults.Parent or pointer then
            snapQueued=false
            return
        end
        local remaining=settleDelay-(os.clock()-lastScroll)
        if remaining>0 then
            task.delay(remaining,snapWhenSettled)
            return
        end
        snapQueued=false
        local stride,maximum=scrollLimits()
        local y=emoteResults.CanvasPosition.Y
        local aligned=math.round(y/stride)*stride
        if y>=maximum-0.75 then aligned=maximum end
        scrollTo(math.clamp(aligned,0,maximum))
    end
    local function queueSnap()
        lastScroll=os.clock()
        if snapQueued or pointer then return end
        snapQueued=true
        task.delay(settleDelay,snapWhenSettled)
    end
    emoteResults.MouseEnter:Connect(function() hovered=true end)
    emoteResults.MouseLeave:Connect(function() hovered=false end)
    emoteResults.InputBegan:Connect(function(input)
        if input.UserInputType==Enum.UserInputType.Touch or input.UserInputType==Enum.UserInputType.MouseButton1 then
            pointer=input
        end
    end)
    track(UserInputService.InputEnded:Connect(function(input)
        if input==pointer then pointer=nil; queueSnap() end
    end))
    track(UserInputService.WindowFocusReleased:Connect(function()
        if pointer then pointer=nil; queueSnap() end
    end))
    for _,property in ipairs({"CanvasPosition","AbsoluteWindowSize","AbsoluteCanvasSize"}) do
        track(emoteResults:GetPropertyChangedSignal(property):Connect(queueSnap))
    end
    ContextActionService:BindActionAtPriority(emoteScrollAction,function(_,inputState,input)
        if not hovered or not emoteResults.Visible
            or (inputState~=Enum.UserInputState.Change and inputState~=Enum.UserInputState.Begin) then
            return Enum.ContextActionResult.Pass
        end
        local wheel=input.Position.Z
        if wheel==0 then return Enum.ContextActionResult.Pass end
        local stride,maximum=scrollLimits()
        local row=math.round(emoteResults.CanvasPosition.Y/stride)
        local step=math.sign(wheel)*math.max(1,math.round(math.abs(wheel)*2))
        if scrollTo(math.clamp((row-step)*stride,0,maximum)) then return Enum.ContextActionResult.Sink end
        return Enum.ContextActionResult.Pass
    end,false,3000,Enum.UserInputType.MouseWheel)
    addCleanup(function() ContextActionService:UnbindAction(emoteScrollAction) end)
end
local emoteView="browse"
local emoteCursor=nil
local emotePages=nil
local emoteQuery=""
local emoteLoading=false
local emoteRequestGeneration=0
state.recoverLocomotionAfterEmote=function(character)
    task.delay(0.25,function()
        if not screenGui.Parent or character~=LocalPlayer.Character or emoteTrack or emoteSyncActive
            or state.emotePlayRequest or state.customPlaybackDirection then return end
        local humanoid=character:FindFirstChildOfClass("Humanoid")
        local animator=humanoid and humanoid:FindFirstChildOfClass("Animator")
        local animate=character:FindFirstChild("Animate")
        if not animator or humanoid.Health<=0 or not animate or not animate:IsA("LocalScript") or not animate.Enabled then return end
        for _,track in ipairs(animator:GetPlayingAnimationTracks()) do
            if track.IsPlaying and track.WeightTarget>0.01 then return end
        end
        -- Animate can retain a stopped native emote as its current track.
        animate.Enabled=false
        animate.Enabled=true
    end)
end
stopEmote=function()
    local character=LocalPlayer.Character
    local stoppedTrack,stoppedAnimation=emoteTrack,emoteAnimation
    local hadPlayback=stoppedTrack or state.customPlaybackDirection
    state.emotePlayRequest=nil
    emoteTrack=nil; emoteAnimation=nil; currentEmoteName=nil
    emoteSyncActive=false; emoteSyncPlayer=nil; emoteSyncAnimationId=nil; emoteSyncElapsed=0
    state.customPlaybackDirection=nil
    state.normalEmoteDirection=nil
    if state.customKeyframeApi then state.customKeyframeApi.stop() end
    if state.customPlaybackApi and state.customPlaybackApi.onStopped then state.customPlaybackApi.onStopped() end
    if stoppedTrack then pcall(function() stoppedTrack:Stop(0.15) end) end
    if stoppedAnimation then task.delay(0.2,function() stoppedAnimation:Destroy() end) end
    if hadPlayback and character then state.recoverLocomotionAfterEmote(character) end
    state.emotePlaybackPaused=false
    emoteResumeBusy=false
    emoteStatus.Text="Emote stopped"
    state.watchPlayingEmoteFavorite(nil)
    if state.refreshNormalEmoteReverseAccents then state.refreshNormalEmoteReverseAccents() end
end
state.emoteModuleTabs.favoriteStopRow=create("Frame",{Size=UDim2.new(1,0,0,32),BackgroundTransparency=1,
    LayoutOrder=nextOrder(),Parent=state.emoteModuleTabs.favorites})
state.emoteModuleTabs.favoriteStopButton=create("TextButton",{Size=UDim2.new(0,76,0,26),Position=UDim2.new(0.5,-38,0,2),
    BackgroundColor3=Color3.fromRGB(85,48,62),BorderSizePixel=0,Text="Stop Emote",
    TextColor3=Color3.fromRGB(235,230,245),TextSize=12,Font=Enum.Font.GothamSemibold,
    Parent=state.emoteModuleTabs.favoriteStopRow})
create("UICorner",{CornerRadius=UDim.new(0,6),Parent=state.emoteModuleTabs.favoriteStopButton})
state.emoteModuleTabs.favoriteStopButton.MouseButton1Click:Connect(stopEmote)
emoteResults.LayoutOrder=nextOrder()
local function playEmote(assetId,name,direction)
    direction=direction==-1 and -1 or 1
    emoteSyncActive=false; emoteSyncPlayer=nil; emoteSyncAnimationId=nil
    stopEmote()
    state.emotePlaybackPaused=false
    local character=LocalPlayer.Character
    local humanoid=character and character:FindFirstChildOfClass("Humanoid")
    local animator=humanoid and humanoid:FindFirstChildOfClass("Animator")
    if not animator and humanoid then animator=Instance.new("Animator"); animator.Parent=humanoid end
    if not animator then emoteStatus.Text="Character Animator unavailable"; return false end
    local savedSpeed=tonumber((state.emoteSpeeds or {})[tostring(assetId)])
    if savedSpeed then
        state.setEmotePlaybackSpeed(savedSpeed)
    end
    local emoteKey="Lucid_"..tostring(assetId)
    local request={}
    state.emotePlayRequest=request
    local track=nil
    local tracksBefore={}
    for _,playing in ipairs(animator:GetPlayingAnimationTracks()) do tracksBefore[playing]=true end
    local nativeOk,nativePlayed=pcall(function()
        local description=humanoid:FindFirstChildOfClass("HumanoidDescription") or humanoid.HumanoidDescription
        description:AddEmote(emoteKey,tonumber(assetId))
        return humanoid:PlayEmote(emoteKey)
    end)
    if nativeOk and nativePlayed then
        task.wait(0.15)
        local newest=nil
        local animate=character:FindFirstChild("Animate")
        for _,playing in ipairs(animator:GetPlayingAnimationTracks()) do
            local animation=playing.Animation
            if not tracksBefore[playing] and animation and not (animate and animation:IsDescendantOf(animate))
                and (not newest or playing.Priority.Value>=newest.Priority.Value) then newest=playing end
        end
        track=newest
        local clipId=track and track.Animation and emoteFavoriteKey(track.Animation.AnimationId)
        local emoteId=emoteFavoriteKey(assetId)
        if nativePlayed and emoteId and clipId and clipId:match("^[1-9]%d*$") and clipId~=emoteId then
            state.emoteClipIds[emoteId]=clipId
        end
    end
    if state.emotePlayRequest~=request or character~=LocalPlayer.Character then
        if not state.emotePlayRequest and not emoteTrack and not emoteSyncActive and track then
            track:Stop(0.15)
            state.recoverLocomotionAfterEmote(character)
        end
        return
    end
    state.emotePlayRequest=nil
    if not track then
        local animation=Instance.new("Animation"); animation.AnimationId="rbxassetid://"..tostring(assetId)
        local ok,loaded=pcall(function() return animator:LoadAnimation(animation) end)
        if not ok or not loaded then
            animation:Destroy(); state.unavailableEmoteIds[tostring(assetId)]=true
            emoteStatus.Text="Unavailable/private emote: "..tostring(name)
            notifyLucid("Emote unavailable",tostring(name).." was denied by Roblox",Color3.fromRGB(230,90,105))
            return false
        end
        emoteAnimation=animation; track=loaded; track:Play(0.15,1,emoteSpeed)
    end
    emoteTrack=track; currentEmoteName=name; state.normalEmoteDirection=direction
    state.emoteCurrent={id=assetId,name=name}; state.emoteLast=state.emoteCurrent
    track.Priority=Enum.AnimationPriority.Action4; track.Looped=state.emoteLoopMode~="Once"; track:AdjustSpeed(direction*emoteSpeed)
    if direction<0 then
        task.spawn(function()
            local deadline=os.clock()+1.5
            while emoteTrack==track and track.Length<=0 and os.clock()<deadline do RunService.Heartbeat:Wait() end
            if emoteTrack==track and state.normalEmoteDirection==-1 then
                pcall(function()
                    if not track.IsPlaying then track:Play(0.03,1,emoteSpeed) end
                    if track.TimePosition<=0.03 and track.Length>0 then track.TimePosition=math.max(track.Length-0.001,0) end
                    track:AdjustSpeed(-emoteSpeed)
                    state.refreshPlayingEmoteFavorite()
                end)
            end
        end)
    end
    emoteStatus.Text=(direction<0 and "Reversed: " or "Playing: ")..name.."  |  "..string.format("%.1fx",emoteSpeed)
    state.watchPlayingEmoteFavorite(track)
    if state.refreshNormalEmoteReverseAccents then state.refreshNormalEmoteReverseAccents() end
    if state.emoteAdvancedOnPlayed then task.defer(state.emoteAdvancedOnPlayed,state.emoteCurrent,track) end
    return true
end
local function reverseNormalEmote(assetId,name)
    if emoteSyncActive then emoteStatus.Text="Reverse is unavailable during Player Sync"; return false end
    local same=emoteTrack and state.emoteCurrent and tostring(state.emoteCurrent.id)==tostring(assetId)
    if not same then return playEmote(assetId,name,-1) end
    local direction=state.normalEmoteDirection==-1 and 1 or -1
    state.normalEmoteDirection=direction
    pcall(function()
        if not emoteTrack.IsPlaying then emoteTrack:Play(0.03,1,emoteSpeed) end
        if direction<0 and emoteTrack.TimePosition<=0.03 and emoteTrack.Length>0 then
            emoteTrack.TimePosition=math.max(emoteTrack.Length-0.001,0)
        end
        emoteTrack:AdjustSpeed(direction*emoteSpeed)
    end)
    emoteStatus.Text=(direction<0 and "Reversed: " or "Playing forward: ")..tostring(name).."  |  "..string.format("%.1fx",emoteSpeed)
    state.refreshPlayingEmoteFavorite()
    if state.refreshNormalEmoteReverseAccents then state.refreshNormalEmoteReverseAccents() end
    return true
end
track(RunService.Heartbeat:Connect(function(dt)
    -- Some games/Animate scripts reset a normal track to 1x after GUI input
    -- ends. Enforce only when the value actually differs, at a low frequency.
    if not emoteSyncActive and currentEmoteName and emoteTrack
        and not state.customPlaybackDirection and not state.emotePlaybackPaused and not state.emotePoseHeld then
        state.emoteSpeedEnforceElapsed=(state.emoteSpeedEnforceElapsed or 0)+dt
        if state.emoteSpeedEnforceElapsed>=(state.lowPerformanceMode and 0.3 or 0.15) then
            state.emoteSpeedEnforceElapsed=0
            pcall(function()
                local desired=(state.normalEmoteDirection==-1 and -1 or 1)*emoteSpeed
                if math.abs(emoteTrack.Speed-desired)>0.001 then emoteTrack:AdjustSpeed(desired) end
            end)
        end
    end
    if emoteSyncActive or not state.keepEmoteMoving or not currentEmoteName or not emoteTrack or emoteResumeBusy then return end
    state.emoteResumeElapsed=(state.emoteResumeElapsed or 0)+dt
    if state.emoteResumeElapsed<(state.lowPerformanceMode and 0.25 or 0.1) then return end
    state.emoteResumeElapsed=0
    if not emoteTrack.IsPlaying then
        emoteResumeBusy=true
        task.defer(function()
            if state.keepEmoteMoving and currentEmoteName and emoteTrack then
                pcall(function()
                    local customDirection=tonumber(state.customPlaybackDirection) or 1
                    local normalDirection=tonumber(state.normalEmoteDirection) or 1
                    emoteTrack.Priority=Enum.AnimationPriority.Action4
                    emoteTrack.Looped=true
                    emoteTrack:Play(0.05,1,emoteSpeed)
                    if (customDirection<0 or normalDirection<0) and emoteTrack.Length>0 then emoteTrack.TimePosition=math.max(emoteTrack.Length-0.001,0) end
                    local desired=customDirection<0 and -(tonumber(state.customEmoteSpeed) or emoteSpeed)
                        or (normalDirection<0 and -emoteSpeed or emoteSpeed)
                    emoteTrack:AdjustSpeed(desired)
                end)
                state.refreshPlayingEmoteFavorite()
            end
            emoteResumeBusy=false
        end)
    end
end))
currentSection=state.emoteModuleTabs.player
sectionLabel("Player Emote Sync",nextOrder())
local emoteSyncSettingsRow=rowFrame(nextOrder(),28)
create("TextLabel",{Size=UDim2.new(1,-78,1,0),BackgroundTransparency=1,Text="Sync tolerance (seconds)",
    TextColor3=Color3.fromRGB(195,185,215),TextSize=11,Font=Enum.Font.Gotham,
    TextXAlignment=Enum.TextXAlignment.Left,Parent=emoteSyncSettingsRow})
local emoteSyncToleranceBox=styledBox(emoteSyncSettingsRow,{Size=UDim2.new(0,70,0,24),
    Position=UDim2.new(1,-70,0.5,-12),Text=tostring(state.emoteSyncTolerance)})
emoteSyncToleranceBox.FocusLost:Connect(function()
    state.emoteSyncTolerance=math.clamp(tonumber(emoteSyncToleranceBox.Text) or state.emoteSyncTolerance,0.01,2)
    emoteSyncToleranceBox.Text=string.format("%.2f",state.emoteSyncTolerance)
end)
local emoteSyncRow=rowFrame(nextOrder(),30)
local emoteSyncBox=styledBox(emoteSyncRow,{Size=UDim2.new(1,-72,0,26),Text="",PlaceholderText="Username or display name"})
local emoteSyncButton=create("TextButton",{Size=UDim2.new(0,64,0,26),Position=UDim2.new(1,-64,0,0),
    BackgroundColor3=Color3.fromRGB(58,120,88),BorderSizePixel=0,Text="Sync",TextColor3=Color3.new(1,1,1),
    TextSize=10,Font=Enum.Font.GothamSemibold,Parent=emoteSyncRow})
create("UICorner",{CornerRadius=UDim.new(0,6),Parent=emoteSyncButton})

local function findEmoteSyncPlayer(query)
    query=tostring(query or ""):match("^%s*(.-)%s*$"):lower()
    if query=="" then return nil end
    for _,player in ipairs(Players:GetPlayers()) do
        if player~=LocalPlayer and (player.Name:lower()==query or player.DisplayName:lower()==query) then return player end
    end
    for _,player in ipairs(Players:GetPlayers()) do
        if player~=LocalPlayer and (player.Name:lower():sub(1,#query)==query
            or player.DisplayName:lower():sub(1,#query)==query) then return player end
    end
end

local function getSyncSourceTrack(player)
    local character=player and player.Character
    if not character then return end
    local animate=character:FindFirstChild("Animate")
    local locomotion={}
    if animate then
        for _,slot in ipairs({"idle","walk","run","jump","fall","climb","swim","swimidle","sit","toolnone","toolslash","toollunge"}) do
            local folder=animate:FindFirstChild(slot)
            if not folder then continue end
            if folder:IsA("Animation") then locomotion[emoteFavoriteKey(folder.AnimationId)]=true end
            for _,animation in ipairs(folder:GetDescendants()) do
                if animation:IsA("Animation") then locomotion[emoteFavoriteKey(animation.AnimationId)]=true end
            end
        end
    end
    local best=nil
    local bestPriority,bestWeight=-math.huge,0
    for _,controller in ipairs(character:GetChildren()) do
        if not (controller:IsA("Humanoid") or controller:IsA("AnimationController")) then continue end
        local animator=controller:FindFirstChildOfClass("Animator")
        if not animator then continue end
        for _,playing in ipairs(animator:GetPlayingAnimationTracks()) do
            local animation=playing.Animation
            if not animation or animation.AnimationId=="" or not playing.IsPlaying or playing.WeightTarget<=0.001
                or animation:FindFirstAncestorOfClass("Tool") then continue end
            local priority=playing.Priority==Enum.AnimationPriority.Core and -1 or playing.Priority.Value
            if locomotion[emoteFavoriteKey(animation.AnimationId)] then priority=-2 end
            local weight=math.max(playing.WeightCurrent,playing.WeightTarget)
            if priority>bestPriority or (priority==bestPriority and weight>bestWeight) then
                best=playing; bestPriority=priority; bestWeight=weight
            end
        end
    end
    return best
end

local function loadSyncedTrack(sourceTrack)
    local animationId=sourceTrack.Animation and sourceTrack.Animation.AnimationId
    if not animationId or animationId=="" then return false end
    if emoteTrack then pcall(function() emoteTrack:Stop(0.05) end) end
    if emoteAnimation then emoteAnimation:Destroy() end
    local humanoid=LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
    local animator=humanoid and humanoid:FindFirstChildOfClass("Animator")
    if not animator and humanoid then animator=Instance.new("Animator"); animator.Parent=humanoid end
    if not animator then return false end
    local animation=Instance.new("Animation"); animation.AnimationId=animationId
    local ok,loaded=pcall(function() return animator:LoadAnimation(animation) end)
    if not ok or not loaded then animation:Destroy(); return false end
    emoteAnimation=animation; emoteTrack=loaded; emoteSyncAnimationId=animationId
    state.emoteSyncLoadDeadline=os.clock()+3
    local assetId=tonumber(tostring(animationId):match("%d+")) or animationId
    local sourceName=sourceTrack.Animation and sourceTrack.Animation.Name or ""
    if sourceName=="" or sourceName:lower()=="animation" then sourceName="Emote "..tostring(assetId) end
    currentEmoteName=sourceName
    state.emoteCurrent={id=assetId,name=sourceName}
    if state.updateCurrentSyncEmote then state.updateCurrentSyncEmote(assetId,sourceName) end
    task.spawn(function()
        local ok,info=pcall(function()
            return game:GetService("MarketplaceService"):GetProductInfo(tonumber(assetId),Enum.InfoType.Asset)
        end)
        if ok and info and info.Name and emoteSyncAnimationId==animationId then
            currentEmoteName=tostring(info.Name); state.emoteCurrent={id=assetId,name=currentEmoteName}
            if state.updateCurrentSyncEmote then state.updateCurrentSyncEmote(assetId,currentEmoteName) end
        end
    end)
    loaded.Priority=Enum.AnimationPriority.Action4; loaded.Looped=sourceTrack.Looped
    loaded:Play(0.05,1,sourceTrack.Speed)
    loaded:AdjustWeight(1,0.05)
    pcall(function() loaded.TimePosition=sourceTrack.TimePosition end)
    return true
end

local function stopEmoteSync(stopPlayback)
    emoteSyncActive=false; emoteSyncPlayer=nil; emoteSyncAnimationId=nil; emoteSyncElapsed=0; emoteSyncMissingSince=nil
    state.emoteCurrent=nil
    if state.updateCurrentSyncEmote then state.updateCurrentSyncEmote(nil,nil) end
    if stopPlayback then stopEmote() end
end

local function beginEmoteSync()
    local player=findEmoteSyncPlayer(emoteSyncBox.Text)
    if not player then emoteStatus.Text="Sync player not found"; return end
    stopEmote()
    emoteSyncPlayer=player; emoteSyncActive=true; emoteSyncElapsed=1; emoteSyncMissingSince=nil
    table.insert(state.emoteRecentSyncPlayers,1,player.Name)
    for index=#state.emoteRecentSyncPlayers,2,-1 do
        if state.emoteRecentSyncPlayers[index]==player.Name then table.remove(state.emoteRecentSyncPlayers,index) end
    end
    while #state.emoteRecentSyncPlayers>6 do table.remove(state.emoteRecentSyncPlayers) end
    saveGlobalEmoteFavorites()
    local humanoid=LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
    local targetHumanoid=player.Character and player.Character:FindFirstChildOfClass("Humanoid")
    if humanoid and targetHumanoid and humanoid.RigType~=targetHumanoid.RigType then
        notifyLucid("Emote rig mismatch","Your rig and "..player.Name.." use different rig types; some poses may distort.",Color3.fromRGB(235,175,70))
    end
    emoteStatus.Text="Waiting for "..player.Name
end
emoteSyncButton.MouseButton1Click:Connect(beginEmoteSync)
emoteSyncBox.FocusLost:Connect(function(enterPressed)
    if enterPressed then beginEmoteSync() end
end)
local stopSyncButton=actionButton("Stop Sync",function(button)
    stopEmoteSync(true); button.Text="Emote sync stopped"
    task.delay(1,function() if button.Parent then button.Text="Stop Sync" end end)
end,Color3.fromRGB(85,48,62))
local currentSyncEmoteRow=rowFrame(nextOrder(),30)
create("TextLabel",{Size=UDim2.new(0,82,1,0),BackgroundTransparency=1,Text="Current Emote",
    TextColor3=Color3.fromRGB(190,180,205),TextSize=10,Font=Enum.Font.Gotham,
    TextXAlignment=Enum.TextXAlignment.Left,Parent=currentSyncEmoteRow})
local currentSyncEmoteName=create("TextLabel",{Size=UDim2.new(1,-116,1,0),Position=UDim2.new(0,84,0,0),
    BackgroundTransparency=1,Text="None",TextColor3=Color3.fromRGB(225,220,235),TextSize=10,
    Font=Enum.Font.GothamSemibold,TextXAlignment=Enum.TextXAlignment.Left,
    TextTruncate=Enum.TextTruncate.AtEnd,Parent=currentSyncEmoteRow})
local currentSyncFavorite=create("TextButton",{Size=UDim2.new(0,28,0,26),Position=UDim2.new(1,-28,0.5,-13),
    BackgroundColor3=Color3.fromRGB(50,45,65),BorderSizePixel=0,Text="☆",
    TextColor3=Color3.fromRGB(155,145,175),TextSize=17,Font=Enum.Font.GothamBold,Parent=currentSyncEmoteRow})
create("UICorner",{CornerRadius=UDim.new(0,5),Parent=currentSyncFavorite})
local function positionCurrentSyncFavorite()
    local nameWidth=math.min(currentSyncEmoteName.TextBounds.X,currentSyncEmoteName.AbsoluteSize.X)
    currentSyncFavorite.Position=UDim2.new(0,84+math.ceil(nameWidth/panelLayoutScale(currentSyncEmoteName))+4,0.5,-13)
end
track(currentSyncEmoteName:GetPropertyChangedSignal("TextBounds"):Connect(positionCurrentSyncFavorite))
track(currentSyncEmoteName:GetPropertyChangedSignal("AbsoluteSize"):Connect(positionCurrentSyncFavorite))
positionCurrentSyncFavorite()
state.updateCurrentSyncEmote=function(id,name)
    state.currentSyncEmote=id and {id=id,name=tostring(name or ("Emote "..tostring(id)))} or nil
    currentSyncEmoteName.Text=state.currentSyncEmote and state.currentSyncEmote.name or "None"
    local favorite=state.currentSyncEmote and state.emoteFavorites[emoteFavoriteKey(state.currentSyncEmote.id)]~=nil
    currentSyncFavorite.Text=favorite and "★" or "☆"
    currentSyncFavorite.TextColor3=favorite and Color3.fromRGB(255,215,55) or Color3.fromRGB(155,145,175)
end
-- Keep live row references until their UI is destroyed. Weak keys can lose
-- Roblox button references while the buttons are still present on screen.
state.emoteFavoriteResultViews={}
addCleanup(function() table.clear(state.emoteFavoriteResultViews) end)
state.refreshAssetEmoteFavoriteViews=function(key)
    state.refreshPlayingEmoteFavorite()
    local synced=state.currentSyncEmote
    if synced and (not key or emoteFavoriteKey(synced.id)==key) then
        state.updateCurrentSyncEmote(synced.id,synced.name)
    end
    for star,view in pairs(state.emoteFavoriteResultViews) do
        if not star.Parent then
            state.emoteFavoriteResultViews[star]=nil
        elseif not key or view.id==key then
            local isFavorite=state.emoteFavorites[view.id]~=nil
            if view.isFavorites and not isFavorite then
                star.Parent:Destroy()
            else
                star.Text=isFavorite and "★" or "☆"
                star.TextColor3=isFavorite and Color3.fromRGB(255,215,55) or Color3.fromRGB(155,145,175)
            end
        end
    end
end
state.toggleAssetEmoteFavorite=function(id,name)
    local key=emoteFavoriteKey(id)
    local isFavorite=state.emoteFavorites[key]==nil
    state.emoteFavorites[key]=isFavorite and {id=key,name=name} or nil
    state.refreshAssetEmoteFavoriteViews(key)
    saveGlobalEmoteFavorites()
end
currentSyncFavorite.MouseButton1Click:Connect(function()
    local item=state.currentSyncEmote
    if item then state.toggleAssetEmoteFavorite(item.id,item.name) end
end)
currentSection=state.emoteModuleTabs.main

track(RunService.Heartbeat:Connect(function(dt)
    if not emoteSyncActive then return end
    emoteSyncElapsed=emoteSyncElapsed+dt
    if emoteSyncElapsed<(state.lowPerformanceMode and 0.25 or 0.12) then return end
    emoteSyncElapsed=0
    if not emoteSyncPlayer or emoteSyncPlayer.Parent~=Players then
        emoteStatus.Text="Sync player left the server"; stopEmoteSync(true); return
    end
    local sourceTrack=getSyncSourceTrack(emoteSyncPlayer)
    if not sourceTrack then
        emoteSyncMissingSince=emoteSyncMissingSince or os.clock()
        -- Brief gaps are normal while switching between emotes.
        if os.clock()-emoteSyncMissingSince>0.45 and emoteSyncAnimationId then
            if emoteTrack and emoteTrack.IsPlaying then pcall(function() emoteTrack:Stop(0.1) end) end
            emoteSyncAnimationId=nil
            state.updateCurrentSyncEmote(nil,nil)
        end
        emoteStatus.Text="Waiting for an emote from "..emoteSyncPlayer.Name
        return
    end
    emoteSyncMissingSince=nil
    local sourceId=sourceTrack.Animation and sourceTrack.Animation.AnimationId
    if not emoteTrack or sourceId~=emoteSyncAnimationId then
        if not loadSyncedTrack(sourceTrack) then emoteStatus.Text="Could not load target emote"; return end
    end
    if emoteTrack.Length<=0 then
        emoteStatus.Text=os.clock()<state.emoteSyncLoadDeadline and "Loading target animation…" or "Target animation unavailable on your avatar"
        return
    end
    if state.emotePoseHeld then
        pcall(function() emoteTrack:AdjustSpeed(0) end)
        emoteStatus.Text="Synced pose held with "..emoteSyncPlayer.Name
        return
    end
    pcall(function()
        emoteTrack.Looped=sourceTrack.Looped
        if not emoteTrack.IsPlaying then emoteTrack:Play(0.05,1,sourceTrack.Speed) end
        local syncMode=state.emoteSyncMode
        if syncMode=="Animation" then emoteTrack:AdjustSpeed(emoteSpeed) else emoteTrack:AdjustSpeed(sourceTrack.Speed) end
        local drift=math.abs(emoteTrack.TimePosition-sourceTrack.TimePosition)
        local trackLength=math.max(emoteTrack.Length,sourceTrack.Length)
        if trackLength>0 then drift=math.min(drift,math.abs(trackLength-drift)) end
        local desired=math.max(0,sourceTrack.TimePosition+(tonumber(state.emoteSyncDelay) or 0))
        if syncMode=="Precise" and drift>state.emoteSyncTolerance then
            emoteTrack.TimePosition=desired
        elseif syncMode=="Smooth" then
            local signedDrift=desired-emoteTrack.TimePosition
            if math.abs(signedDrift)>state.emoteSyncTolerance*3 then emoteTrack.TimePosition=desired
            else emoteTrack:AdjustSpeed(math.clamp(sourceTrack.Speed+signedDrift*0.35,0.1,5)) end
        end
    end)
    emoteStatus.Text="Synced with "..emoteSyncPlayer.Name.." | "..tostring(state.emoteSyncMode).." | "..tostring(sourceId)
end))
state.emoteSearch={}
function state.emoteSearch.normalize(value)
    return tostring(value or ""):lower():gsub("%p", ""):gsub("%s+", " "):match("^%s*(.-)%s*$")
end
function state.emoteSearch.rank(name,query)
    local text=state.emoteSearch.normalize(name)
    local needle=state.emoteSearch.normalize(query)
    if needle=="" then return 0 end
    local compact=text:gsub("%s", "")
    local wanted=needle:gsub("%s", "")
    if text==needle or compact==wanted then return 0 end
    if compact:sub(1,#wanted)==wanted then return 1 end
    if compact:find(wanted,1,true) then return 2 end
    for word in needle:gmatch("%S+") do
        if not text:find(word,1,true) then return nil end
    end
    return 3
end
function state.emoteSearch.sort(items,query,equippedFirst)
    table.sort(items,function(a,b)
        if equippedFirst then
            local aEquipped,bEquipped=a.equipped==true,b.equipped==true
            if aEquipped~=bEquipped then return aEquipped end
        end
        local ar=state.emoteSearch.rank(a.name,query) or 4
        local br=state.emoteSearch.rank(b.name,query) or 4
        if ar~=br then return ar<br end
        local an,bn=state.emoteSearch.normalize(a.name),state.emoteSearch.normalize(b.name)
        if an==bn then return tostring(a.id)<tostring(b.id) end
        return an<bn
    end)
end
function state.emoteSearch.bind(box,callback,ready,invalidate)
    local revision=0
    local function submit()
        revision+=1
        if screenGui.Parent and (not ready or ready()) then callback() end
    end
    box:GetPropertyChangedSignal("Text"):Connect(function()
        revision+=1
        local request=revision
        if invalidate then invalidate() end
        task.delay(0.2,function()
            if request==revision and box.Parent and screenGui.Parent and (not ready or ready()) then callback() end
        end)
    end)
    return submit
end
function state.emoteSearch.addClear(box)
    local size=box.Size
    box.Size=UDim2.new(size.X.Scale,size.X.Offset-26,size.Y.Scale,size.Y.Offset)
    local position=box.Position
    local button=create("TextButton",{Size=UDim2.new(0,22,0,22),
        Position=UDim2.new(position.X.Scale+size.X.Scale,position.X.Offset+size.X.Offset-24,position.Y.Scale,position.Y.Offset+2),
        BackgroundTransparency=1,BorderSizePixel=0,Text="×",TextSize=16,Font=Enum.Font.Gotham,
        TextColor3=Color3.fromRGB(165,165,175),Parent=box.Parent})
    button.MouseButton1Click:Connect(function() box.Text="" end)
end
local function clearEmoteResults()
    for _,child in ipairs(emoteResults:GetChildren()) do if child:IsA("GuiObject") then child:Destroy() end end
    for button in pairs(state.emoteReverseViews) do if not button.Parent then state.emoteReverseViews[button]=nil end end
end
state.refreshNormalEmoteReverseAccents=function()
    for button,refresh in pairs(state.emoteReverseViews) do
        if button.Parent then refresh() else state.emoteReverseViews[button]=nil end
    end
end
local loadEmoteResults
local function createEmoteResult(id,name,parent,isEquipped,isCatalogEmote)
    local row=create("Frame",{Size=UDim2.new(1,-4,0,emoteRowHeight),BackgroundTransparency=1,Parent=parent or emoteResults})
    local key=tostring(id)
    local favoriteKey=emoteFavoriteKey(id)
    local unavailable=state.unavailableEmoteIds[key]==true
    local function displayName()
        local prefix=isEquipped and "E | " or ""
        return prefix..(unavailable and ("Unavailable — "..name) or (state.emoteAliases[key] or name))
    end
    local button=create("TextButton",{Size=UDim2.new(1,-94,0,28),BackgroundColor3=Color3.fromRGB(45,40,62),
        BorderSizePixel=0,Text=displayName(),
        TextColor3=unavailable and Color3.fromRGB(220,120,135) or Color3.fromRGB(230,225,240),TextSize=11,
        Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd,Parent=row})
    create("UIPadding",{PaddingLeft=UDim.new(0,8),Parent=button})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=button})
    local reverse=create("TextButton",{Size=UDim2.new(0,28,0,28),Position=UDim2.new(1,-90,0,0),
        BackgroundColor3=Color3.fromRGB(40,36,52),BorderSizePixel=0,Text="<<",
        TextColor3=Color3.fromRGB(180,175,195),TextSize=10,Font=Enum.Font.GothamBold,Parent=row})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=reverse})
    local star=create("TextButton",{Size=UDim2.new(0,30,0,28),Position=UDim2.new(1,-30,0,0),
        BackgroundColor3=Color3.fromRGB(55,48,70),BorderSizePixel=0,
        Text=state.emoteFavorites[favoriteKey] and "★" or "☆",
        TextColor3=state.emoteFavorites[favoriteKey] and Color3.fromRGB(255,215,55) or Color3.fromRGB(155,145,175),
        TextSize=17,Font=Enum.Font.GothamBold,Parent=row})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=star})
    state.emoteFavoriteResultViews[star]={id=favoriteKey,isFavorites=emoteView=="favorites" and row.Parent==emoteResults}
    star.Destroying:Connect(function() state.emoteFavoriteResultViews[star]=nil end)
    local context=create("TextButton",{Size=UDim2.new(0,26,0,28),Position=UDim2.new(1,-60,0,0),
        BackgroundColor3=Color3.fromRGB(40,36,52),BorderSizePixel=0,Text="...",
        TextColor3=Color3.fromRGB(210,200,230),TextSize=13,Font=Enum.Font.GothamBold,Parent=row})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=context})
    local function openContext()
        if state.openEmoteContextMenu then
            state.openEmoteContextMenu({id=id,name=name,isCatalogEmote=isCatalogEmote},context)
        end
    end
    context.MouseButton1Click:Connect(openContext)
    button.MouseButton2Click:Connect(openContext)
    local function refreshReverse()
        if not reverse.Parent then return end
        local reversing=not emoteSyncActive and state.normalEmoteDirection==-1 and state.emoteCurrent
            and tostring(state.emoteCurrent.id)==tostring(id)
        reverse.BackgroundColor3=reversing and Color3.fromRGB(125,42,55) or Color3.fromRGB(40,36,52)
        reverse.TextColor3=reversing and Color3.fromRGB(255,225,230) or Color3.fromRGB(180,175,195)
    end
    state.emoteReverseViews[reverse]=refreshReverse; refreshReverse()
    button.MouseButton1Click:Connect(function()
        if state.unavailableEmoteIds[key] or playEmote(id,name)==false then
            unavailable=true
            button.Text=displayName(); button.TextColor3=Color3.fromRGB(220,120,135)
        end
    end)
    reverse.MouseButton1Click:Connect(function() reverseNormalEmote(id,name) end)
    star.MouseButton1Click:Connect(function()
        state.toggleAssetEmoteFavorite(id,name)
    end)
end

-- Named emote-list presets are separate from movement-state presets and
-- playlists. One shared context menu serves normal and custom emote rows.
state.initializeEmoteCollections=function()
    local selected=nil
    local render,renderMenu
    local menuMode,menuItem,menuPreset=nil,nil,nil
    local function validName(value)
        if type(value)~="string" then return nil end
        local name=value:match("^%s*(.-)%s*$")
        return #name>0 and #name<=48 and not name:find("[%c]") and name or nil
    end
    local function cleanItem(item)
        if type(item)~="table" then return nil end
        if type(item.customKey)=="string" and item.customKey~="" then
            return {customKey=item.customKey,name=tostring(item.name or item.customKey)}
        end
        local id=tonumber(item.id)
        if not id or id~=id or id<=0 or id>=math.huge or id%1~=0 then return nil end
        return {id=string.format("%.0f",id),name=tostring(item.name or ("Emote "..id))}
    end
    local function itemKey(item)
        return item.customKey and ("custom:"..item.customKey) or ("id:"..item.id)
    end
    local function sanitize()
        local clean={}
        for rawName,list in pairs(type(state.emoteCollections)=="table" and state.emoteCollections or {}) do
            local name=validName(rawName)
            if name and type(list)=="table" then
                local items,seen={},{}
                for _,rawItem in ipairs(list) do
                    local item=cleanItem(rawItem)
                    if item and not seen[itemKey(item)] then
                        seen[itemKey(item)]=true; table.insert(items,item)
                    end
                end
                clean[name]=items
            end
        end
        state.emoteCollections=clean
    end
    sanitize()
    local function names()
        local result={}
        for name in pairs(state.emoteCollections) do table.insert(result,name) end
        table.sort(result,function(a,b) return a:lower()<b:lower() end)
        return result
    end
    local function existingName(query)
        for name in pairs(state.emoteCollections) do if name:lower()==query:lower() then return name end end
    end
    local function contains(list,item)
        for index,entry in ipairs(list) do if itemKey(entry)==itemKey(item) then return index end end
    end
    local function commit(message)
        local saved=saveGlobalEmoteFavorites()
        if render then render() end
        if renderMenu and menuMode=="emote" then renderMenu() end
        notifyLucid("Emote preset",message..(saved and " • saved" or " • session only: file save unavailable"),
            saved and Color3.fromRGB(75,210,120) or Color3.fromRGB(235,175,70))
    end
    state.emoteCollectionApi={
        create=function(value)
            local name=validName(value)
            if not name then return false,"Use a preset name of 1–48 characters" end
            local existing=existingName(name)
            if existing then selected=existing; if render then render() end; return false,"That preset already exists" end
            state.emoteCollections[name]={}; selected=name; commit("Created "..name)
            return true,name
        end,
        rename=function(oldName,value)
            local name=validName(value)
            if not name then return false,"Use a preset name of 1–48 characters" end
            if not state.emoteCollections[oldName] then return false,"Preset no longer exists" end
            local existing=existingName(name)
            if existing and existing~=oldName then return false,"That preset name already exists" end
            local list=state.emoteCollections[oldName]
            state.emoteCollections[oldName]=nil; state.emoteCollections[name]=list
            if selected==oldName then selected=name end
            commit("Renamed to "..name); return true,name
        end,
        remove=function(name)
            if not state.emoteCollections[name] then return false,"Preset no longer exists" end
            state.emoteCollections[name]=nil
            if selected==name then selected=nil end
            commit("Deleted list "..name.."; emotes kept in their libraries")
            return true,name
        end,
        toggle=function(name,rawItem)
            local list,item=state.emoteCollections[name],cleanItem(rawItem)
            if not list or not item then return false,"Preset or emote is unavailable" end
            local index=contains(list,item)
            if index then table.remove(list,index) else table.insert(list,item) end
            commit((index and "Removed from " or "Added to ")..name)
            return true,name
        end,
        refresh=function()
            sanitize()
            if selected and not state.emoteCollections[selected] then selected=nil end
            if render then render() end
        end,
    }
    local function small(parent,text,width,position,callback)
        local button=create("TextButton",{Size=UDim2.new(width.Scale,width.Offset,0,26),Position=position,
            BackgroundColor3=Color3.fromRGB(62,52,92),BorderSizePixel=0,Text=text,TextSize=10,
            TextColor3=Color3.fromRGB(235,230,245),Font=Enum.Font.Gotham,Parent=parent})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=button})
        if callback then button.MouseButton1Click:Connect(callback) end
        return button
    end
    local popup=create("Frame",{Name="LucidEmoteContextMenu",Size=UDim2.fromOffset(260,252),
        BackgroundColor3=Color3.fromRGB(24,22,34),BorderSizePixel=0,Visible=false,ZIndex=180,Parent=screenGui})
    create("UICorner",{CornerRadius=UDim.new(0,8),Parent=popup})
    create("UIStroke",{Color=Color3.fromRGB(110,85,160),Thickness=1,Parent=popup})
    local title=create("TextLabel",{Size=UDim2.new(1,-42,0,28),Position=UDim2.fromOffset(8,2),
        BackgroundTransparency=1,Text="",TextSize=11,TextColor3=Color3.fromRGB(235,225,245),
        Font=Enum.Font.GothamSemibold,TextXAlignment=Enum.TextXAlignment.Left,
        TextTruncate=Enum.TextTruncate.AtEnd,ZIndex=181,Parent=popup})
    local body=create("Frame",{Size=UDim2.new(1,-16,1,-38),Position=UDim2.fromOffset(8,34),
        BackgroundTransparency=1,ZIndex=181,Parent=popup})
    local function closeMenu()
        popup.Visible=false; menuMode=nil; menuItem=nil; menuPreset=nil
        local focused=UserInputService:GetFocusedTextBox()
        if focused and focused:IsDescendantOf(popup) then focused:ReleaseFocus() end
    end
    state.closeEmoteContextMenu=closeMenu
    local close=small(popup,"X",UDim.new(0,26),UDim2.new(1,-30,0,3),closeMenu)
    close.ZIndex=182
    local function openPopup(anchor)
        local viewport=workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(800,600)
        local position=anchor and anchor.AbsolutePosition or Vector2.new(viewport.X/2-130,viewport.Y/2-126)
        popup.Position=UDim2.fromOffset(math.clamp(position.X-230,8,math.max(8,viewport.X-268)),
            math.clamp(position.Y+28,8,math.max(8,viewport.Y-260)))
        popup.Visible=true; renderMenu()
    end
    local function menuLabel(text,y,height)
        return create("TextLabel",{Size=UDim2.new(1,0,0,height or 20),Position=UDim2.fromOffset(0,y),
            BackgroundTransparency=1,Text=text,TextSize=10,TextWrapped=true,
            TextColor3=Color3.fromRGB(190,180,210),Font=Enum.Font.Gotham,
            TextXAlignment=Enum.TextXAlignment.Left,ZIndex=182,Parent=body})
    end
    renderMenu=function()
        if not popup.Visible then return end
        for _,child in ipairs(body:GetChildren()) do child:Destroy() end
        if menuMode=="emote" and menuItem then
            title.Text=tostring(menuItem.name)
            local states=state.emoteStatesApi
            local canSetState=states and states.getItemValue(menuItem)
            local offset=canSetState and 30 or 0
            if canSetState then
                local setState=small(body,"Set as State",UDim.new(1,0),UDim2.fromOffset(0,0),function()
                    menuMode="state"; renderMenu()
                end)
                setState.ZIndex=182
            end
            menuLabel("Choose lists — one emote can belong to several",offset,22)
            local list=create("ScrollingFrame",{Size=UDim2.new(1,0,0,146-offset),Position=UDim2.fromOffset(0,26+offset),
                BackgroundTransparency=1,BorderSizePixel=0,ScrollBarThickness=3,CanvasSize=UDim2.new(),
                ZIndex=182,Parent=body})
            local presetNames=names()
            list.CanvasSize=UDim2.fromOffset(0,#presetNames*29)
            if #presetNames==0 then menuLabel("Create a named emote list in Presets first",38+offset,48) end
            for index,name in ipairs(presetNames) do
                local added=contains(state.emoteCollections[name],menuItem)~=nil
                local choice=small(list,(added and "[x] " or "[ ] ")..name,UDim.new(1,-4),
                    UDim2.fromOffset(0,(index-1)*29),function() state.emoteCollectionApi.toggle(name,menuItem) end)
                choice.TextXAlignment=Enum.TextXAlignment.Left; choice.TextTruncate=Enum.TextTruncate.AtEnd
                choice.ZIndex=183
                create("UIPadding",{PaddingLeft=UDim.new(0,6),Parent=choice})
            end
            local manage=small(body,"Open Presets / Create List",UDim.new(1,0),UDim2.fromOffset(0,181),function()
                state.emoteModuleTabs.set("Presets")
            end)
            manage.ZIndex=182
        elseif menuMode=="state" and menuItem and state.emoteStatesApi then
            local states,item=state.emoteStatesApi,menuItem
            title.Text="Set as State"
            local emoteName=menuLabel(item.name,0,23)
            emoteName.TextWrapped=false; emoteName.TextTruncate=Enum.TextTruncate.AtEnd
            for index,slot in ipairs(states.slots) do
                local column=(index-1)%3
                local row=math.floor((index-1)/3)
                local choice=small(body,slot.label or slot.key,UDim.new(1/3,-4),
                    UDim2.new(column/3,2,0,29+row*32),function()
                        closeMenu()
                        states.setItem(slot,item)
                    end)
                choice.ZIndex=182
            end
            local back=small(body,"Back",UDim.new(1,0),UDim2.fromOffset(0,130),function()
                menuMode="emote"; renderMenu()
            end)
            back.ZIndex=182
        elseif menuMode=="preset" and menuPreset then
            local original=menuPreset
            title.Text="Preset: "..original
            local rename=styledBox(body,{Size=UDim2.new(1,0,0,26),Text=original,ClearTextOnFocus=false,ZIndex=182})
            local save=small(body,"Rename",UDim.new(1,0),UDim2.fromOffset(0,33),function()
                local ok,message=state.emoteCollectionApi.rename(original,rename.Text)
                if ok then closeMenu() else notifyLucid("Preset not renamed",message,Color3.fromRGB(230,90,105)) end
            end)
            save.ZIndex=182
            local remove=small(body,"Delete List",UDim.new(1,0),UDim2.fromOffset(0,66))
            remove.ZIndex=182; remove.BackgroundColor3=Color3.fromRGB(95,48,60)
            remove.MouseButton1Click:Connect(function()
                if remove.Text~="Confirm Delete List" then remove.Text="Confirm Delete List"; return end
                closeMenu(); state.emoteCollectionApi.remove(original)
            end)
            menuLabel("Deleting a list never deletes your emotes, favorites, or custom animations.",101,52)
        end
    end
    state.openEmoteContextMenu=function(rawItem,anchor)
        local item=cleanItem(rawItem)
        if not item then return end
        item.isCatalogEmote=rawItem.isCatalogEmote==true
        menuMode="emote"; menuItem=item; menuPreset=nil; openPopup(anchor)
    end
    local function openPresetMenu(name,anchor)
        if not name or not state.emoteCollections[name] then return end
        menuMode="preset"; menuItem=nil; menuPreset=name; openPopup(anchor)
    end
    sectionLabel("Named Emote Lists",nextOrder())
    local hint=rowFrame(nextOrder(),36)
    create("TextLabel",{Size=UDim2.fromScale(1,1),BackgroundTransparency=1,
        Text="Create a list, then use ... on emotes to add them.\nLists are saved with your global emote library.",
        TextSize=10,TextWrapped=true,TextColor3=Color3.fromRGB(185,175,205),Font=Enum.Font.Gotham,
        TextXAlignment=Enum.TextXAlignment.Left,Parent=hint})
    local nameRow=rowFrame(nextOrder(),30)
    local nameBox=styledBox(nameRow,{Size=UDim2.new(1,-72,0,26),Text="",PlaceholderText="New emote preset name..."})
    local function createPreset()
        local ok,message=state.emoteCollectionApi.create(nameBox.Text)
        if ok then nameBox.Text="" else notifyLucid("Preset not created",message,Color3.fromRGB(230,90,105)) end
    end
    small(nameRow,"Create",UDim.new(0,66),UDim2.new(1,-66,0,0),createPreset)
    nameBox.FocusLost:Connect(function(enter) if enter then createPreset() end end)
    local selectRow=rowFrame(nextOrder(),30)
    local rosterOpen=false
    local selectButton=small(selectRow,"Preset: Select...",UDim.new(1,-34),UDim2.new(),function()
        rosterOpen=not rosterOpen; render()
    end)
    selectButton.TextTruncate=Enum.TextTruncate.AtEnd
    local manage=small(selectRow,"...",UDim.new(0,28),UDim2.new(1,-28,0,0),function()
        if selected then openPresetMenu(selected,selectRow)
        else notifyLucid("Emote presets","Select or create a list first",Color3.fromRGB(235,175,70)) end
    end)
    local rosterRow=rowFrame(nextOrder(),0)
    local roster=create("ScrollingFrame",{Size=UDim2.fromScale(1,1),BackgroundTransparency=1,
        BorderSizePixel=0,ScrollBarThickness=3,CanvasSize=UDim2.new(),Visible=false,Parent=rosterRow})
    local entriesRow=rowFrame(nextOrder(),40)
    local entries=create("ScrollingFrame",{Size=UDim2.fromScale(1,1),BackgroundTransparency=1,
        BorderSizePixel=0,ScrollBarThickness=3,AutomaticCanvasSize=Enum.AutomaticSize.Y,
        CanvasSize=UDim2.new(),Parent=entriesRow})
    create("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,3),Parent=entries})
    render=function()
        local presetNames=names()
        local list=selected and state.emoteCollections[selected] or nil
        selectButton.Text=list and ("Preset: "..selected.." ("..#list..")") or "Preset: Select..."
        for _,child in ipairs(roster:GetChildren()) do child:Destroy() end
        roster.Visible=rosterOpen
        rosterRow.Size=UDim2.new(1,0,0,rosterOpen and math.min(120,math.max(28,#presetNames*29)) or 0)
        roster.CanvasSize=UDim2.fromOffset(0,#presetNames*29)
        if rosterOpen then
            for index,name in ipairs(presetNames) do
                local choice=small(roster,name.." ("..#state.emoteCollections[name]..")",UDim.new(1,-4),
                    UDim2.fromOffset(0,(index-1)*29),function() selected=name; rosterOpen=false; closeMenu(); render() end)
                choice.TextTruncate=Enum.TextTruncate.AtEnd
                choice.MouseButton2Click:Connect(function() openPresetMenu(name,choice) end)
            end
        end
        for _,child in ipairs(entries:GetChildren()) do if child:IsA("GuiObject") then child:Destroy() end end
        state.refreshNormalEmoteReverseAccents()
        local sorted={}
        for _,item in ipairs(list or {}) do table.insert(sorted,item) end
        table.sort(sorted,function(a,b) return a.name:lower()<b.name:lower() end)
        entriesRow.Size=UDim2.new(1,0,0,math.min(220,math.max(40,#sorted*33)))
        if #sorted==0 then
            create("TextLabel",{Size=UDim2.new(1,0,0,36),BackgroundTransparency=1,TextWrapped=true,
                Text=list and "Empty list — add emotes using their ... button" or "Select or create an emote list",
                TextSize=10,TextColor3=Color3.fromRGB(180,170,195),Font=Enum.Font.Gotham,Parent=entries})
        end
        for _,item in ipairs(sorted) do
            if item.id then createEmoteResult(item.id,item.name,entries)
            else
                local source=state.emoteCustoms[item.customKey]
                local row=create("Frame",{Size=UDim2.new(1,-4,0,30),BackgroundTransparency=1,Parent=entries})
                local play=small(row,(source and "[Custom] " or "[Missing Custom] ")..tostring(source and source.name or item.name),
                    UDim.new(1,-34),UDim2.new(),function()
                        if state.playCustomCollectionItem then
                            local ok,message=state.playCustomCollectionItem(item.customKey)
                            if not ok and message then notifyLucid("Custom emote unavailable",message,Color3.fromRGB(230,90,105)) end
                        end
                    end)
                play.TextTruncate=Enum.TextTruncate.AtEnd
                local context=small(row,"...",UDim.new(0,28),UDim2.new(1,-28,0,0))
                local function openContext() state.openEmoteContextMenu(item,context) end
                context.MouseButton1Click:Connect(openContext); play.MouseButton2Click:Connect(openContext)
            end
        end
    end
    track(UserInputService.InputBegan:Connect(function(input)
        if not popup.Visible then return end
        if input.KeyCode==Enum.KeyCode.Escape then closeMenu(); return end
        if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
            local pointer=input.UserInputType==Enum.UserInputType.Touch and input.Position or UserInputService:GetMouseLocation()
            if not screenGui.IgnoreGuiInset then
                local inset=game:GetService("GuiService"):GetGuiInset()
                pointer=Vector2.new(pointer.X-inset.X,pointer.Y-inset.Y)
            end
            local p,s=popup.AbsolutePosition,popup.AbsoluteSize
            if pointer.X<p.X or pointer.X>p.X+s.X or pointer.Y<p.Y or pointer.Y>p.Y+s.Y then closeMenu() end
        end
    end))
    track(mainFrame:GetPropertyChangedSignal("Visible"):Connect(function()
        if not mainFrame.Visible and not categoryMeta.Emotes.dock.Visible then closeMenu() end
    end))
    track(categoryMeta.Emotes.dock:GetPropertyChangedSignal("Visible"):Connect(function()
        if not categoryMeta.Emotes.dock.Visible then closeMenu() end
    end))
    track(categoryMeta.Emotes.wrapper:GetPropertyChangedSignal("Visible"):Connect(function()
        if not categoryMeta.Emotes.wrapper.Visible and not categoryMeta.Emotes.dock.Visible then closeMenu() end
    end))
    track(categoryMeta.Emotes.body:GetPropertyChangedSignal("Visible"):Connect(function()
        if not categoryMeta.Emotes.body.Visible then closeMenu() end
    end))
    track(state.emoteModuleTabs.presets:GetPropertyChangedSignal("Visible"):Connect(function()
        if state.emoteModuleTabs.presets.Visible then render() end
    end))
    addCleanup(function()
        closeMenu(); state.closeEmoteContextMenu=nil; state.openEmoteContextMenu=nil; state.emoteCollectionApi=nil
    end)
    render()
end

-- Browse emotes belonging to any player currently in this server. Equipped
-- emotes come from HumanoidDescription; unequipped ownership is supplemented
-- from the public Roblox inventory API when the player's inventory is open.
state.initializePlayerEmoteBrowser=function()
    local previousSection=currentSection
    currentSection=state.emoteModuleTabs.player
    local libraryHeading=sectionLabel("Player Emote Library",nextOrder())
    local playerRow=rowFrame(nextOrder(),30)
    local playerBox=styledBox(playerRow,{Size=UDim2.new(1,-72,0,26),Text="",PlaceholderText="In-game username/display name"})
    local loadButton=create("TextButton",{Size=UDim2.new(0,64,0,26),Position=UDim2.new(1,-64,0,0),
        BackgroundColor3=Color3.fromRGB(58,120,88),BorderSizePixel=0,Text="Load",
        TextColor3=Color3.new(1,1,1),TextSize=10,Font=Enum.Font.GothamSemibold,Parent=playerRow})
    create("UICorner",{CornerRadius=UDim.new(0,6),Parent=loadButton})
    local playerStopRow=rowFrame(nextOrder(),24)
    local playerStopButton=create("TextButton",{Size=UDim2.new(0,64,0,26),Position=UDim2.new(0.5,-32,0,0),
        BackgroundColor3=Color3.fromRGB(85,48,62),BorderSizePixel=0,Text="Stop",
        TextColor3=Color3.fromRGB(235,230,245),TextSize=11,Font=Enum.Font.GothamSemibold,
        Parent=playerStopRow})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=playerStopButton})
    playerStopButton.MouseButton1Click:Connect(function()
        stopEmote(); playerStopButton.Text="Stopped"
        task.delay(1,function() if playerStopButton.Parent then playerStopButton.Text="Stop" end end)
    end)
    local filterRow=rowFrame(nextOrder(),30)
    local filterBox=styledBox(filterRow,{Size=UDim2.new(1,0,0,26),Text="",PlaceholderText="Filter this player's emotes..."})
    local status=create("TextLabel",{Size=UDim2.new(1,0,0,36),AutomaticSize=Enum.AutomaticSize.Y,BackgroundTransparency=1,
        Text="Enter yourself or another player currently in this server.",TextWrapped=true,
        TextColor3=Color3.fromRGB(165,155,185),TextSize=10,Font=Enum.Font.Gotham,
        TextXAlignment=Enum.TextXAlignment.Left,TextYAlignment=Enum.TextYAlignment.Top,
        LayoutOrder=nextOrder(),Parent=currentSection})
    local function findPlayer(query)
        query=tostring(query or ""):match("^%s*(.-)%s*$"):gsub("^@",""):lower()
        if query=="" then return LocalPlayer end
        for _,player in ipairs(Players:GetPlayers()) do
            if player.Name:lower()==query or player.DisplayName:lower()==query then return player end
        end
        for _,player in ipairs(Players:GetPlayers()) do
            if player.Name:lower():sub(1,#query)==query or player.DisplayName:lower():sub(1,#query)==query then return player end
        end
    end
    local librarySummary
    local requestGeneration=0
    local pageLimit=20
    local inventoryConsent
    local inventoryPromptPending=false
    local inventoryConsentConnection

    local function decodeInventoryPage(body,httpStatus)
        if httpStatus==401 or httpStatus==403 then
            return nil,"inventory access restricted (HTTP "..httpStatus..")",true
        end
        if httpStatus==429 then return nil,"inventory rate limited; try again shortly",true end
        if httpStatus and httpStatus>0 and (httpStatus<200 or httpStatus>=300) then
            return nil,"inventory request failed (HTTP "..httpStatus..")"
        end
        if type(body)=="string" then
            local ok,data=pcall(function() return HttpService:JSONDecode(body) end)
            if ok and type(data)=="table" then
                if type(data.data)=="table" then return data end
                local err=type(data.errors)=="table" and data.errors[1]
                if type(err)=="table" and tonumber(err.code)==3 then return nil,"inventory access restricted",true end
            end
        end
        return nil,"inventory unavailable"
    end

    local function fetchInventoryPage(url)
        local ok,response=pcall(function() return game:HttpGet(url,true) end)
        local statusCode
        if not ok then
            local httpError=tostring(response):upper()
            statusCode=tonumber(httpError:match("HTTP%s*[:=]?%s*(%d%d%d)")
                or httpError:match("HTTP%s*ERROR%s*[:=]?%s*(%d%d%d)"))
            if not statusCode then
                if httpError:find("FORBIDDEN",1,true) then statusCode=403
                elseif httpError:find("UNAUTHORIZED",1,true) then statusCode=401 end
            end
        end
        local data,problem,terminal=decodeInventoryPage(ok and response or nil,statusCode)
        if data or terminal then return data,problem,terminal end
        local requestHttp=type(request)=="function" and request or http_request
        if type(requestHttp)=="function" then
            local requestOk,result=pcall(requestHttp,{Url=url,Method="GET",Headers={Accept="application/json"}})
            if requestOk and type(result)=="table" then
                return decodeInventoryPage(result.Body,tonumber(result.StatusCode))
            end
        end
        return nil,problem
    end

    local function inventoryItem(entry)
        if type(entry)~="table" then return end
        local asset=type(entry.asset)=="table" and entry.asset or {}
        return entry.assetId or entry.AssetId or asset.id or asset.assetId,
            entry.name or entry.assetName or entry.Name or asset.name
    end

    local function loadPublicInventory(userId,addItem,isCurrent)
        local base="https://inventory.roblox.com/v2/users/"..userId.."/inventory"
        local endpoint=base.."/61?limit=100&sortOrder=Asc"
        local cursor
        local seenCursors={}
        local count=0
        for page=1,pageLimit do
            local url=cursor and (endpoint.."&cursor="..HttpService:UrlEncode(cursor)) or endpoint
            local data,problem,terminal=fetchInventoryPage(url)
            if not isCurrent() then return count,"cancelled" end
            local empty=data and next(data.data)==nil and not (type(data.nextPageCursor)=="string" and data.nextPageCursor~="")
            if page==1 and not terminal and (not data or empty) then
                local alternate=base.."?assetTypes=EmoteAnimation&limit=100&sortOrder=Asc"
                local alternateData,alternateProblem,alternateTerminal=fetchInventoryPage(alternate)
                if not isCurrent() then return count,"cancelled" end
                if alternateData or alternateTerminal or not data then
                    data,problem=alternateData,alternateProblem
                    endpoint=alternate
                end
            end
            if not data then
                return count,(count>0 and "partial inventory; " or "")..problem
            end
            for _,entry in ipairs(data.data) do
                local id,name=inventoryItem(entry)
                if addItem(id,name,false) then count+=1 end
            end
            cursor=data.nextPageCursor
            if type(cursor)~="string" or cursor=="" then return count end
            if seenCursors[cursor] then break end
            seenCursors[cursor]=true
        end
        return count,"partial inventory; paging limit reached"
    end

    local function loadOwnInventory(addItem,isCurrent)
        if not inventoryConsent then
            status.Text="Allow inventory access in the Roblox prompt to load your owned emotes."
            if not inventoryPromptPending then
                inventoryConsent=nil
                inventoryPromptPending=true
                local ok=pcall(function()
                    if not inventoryConsentConnection then
                        inventoryConsentConnection=track(AvatarEditorService.PromptAllowInventoryReadAccessCompleted:Connect(function(result)
                            inventoryConsent=result==Enum.AvatarPromptResult.Success
                            inventoryPromptPending=false
                        end))
                    end
                    AvatarEditorService:PromptAllowInventoryReadAccess()
                end)
                if not ok then
                    inventoryPromptPending=false
                    return "inventory permission prompt unavailable"
                end
            end
            local deadline=os.clock()+30
            while inventoryPromptPending and isCurrent() and os.clock()<deadline do task.wait(0.1) end
            if not isCurrent() then return "cancelled" end
            if not inventoryConsent then
                return inventoryPromptPending and "inventory permission pending" or "inventory permission declined"
            end
        end
        local ok,problem=pcall(function()
            local pages=AvatarEditorService:GetInventoryAsync({Enum.AvatarAssetType.EmoteAnimation})
            for page=1,pageLimit do
                if not isCurrent() then return "cancelled" end
                for _,entry in ipairs(pages:GetCurrentPage()) do
                    local id,name=inventoryItem(entry)
                    addItem(id,name,false)
                end
                if pages.IsFinished then return nil end
                if page==pageLimit then break end
                pages:AdvanceToNextPageAsync()
            end
            return "partial inventory; paging limit reached"
        end)
        if not ok then return "Roblox inventory request failed" end
        return problem
    end

    local function addAvatarEmotes(description,addItem)
        local equippedNames={}
        for _,entry in ipairs(description:GetEquippedEmotes()) do
            local name=tostring(entry.Name or ""):match("^%s*(.-)%s*$")
            if name~="" then equippedNames[name:lower()]=true end
            addItem(entry.Id or entry.AssetId,name,true)
        end
        for name,ids in pairs(description:GetEmotes()) do
            local key=tostring(name):match("^%s*(.-)%s*$"):lower()
            for _,id in ipairs(ids) do addItem(id,name,equippedNames[key]==true) end
        end
    end
    local function renderPlayerEmotes()
        emoteRequestGeneration+=1
        emoteLoading=false; emoteSearchButton.Text="Search"
        emoteView="player"; clearEmoteResults(); emoteResults.Parent=state.emoteModuleTabs.player
        local query=filterBox.Text
        local matches={}
        for _,item in ipairs(state.playerEmoteBrowserResults or {}) do
            if state.emoteSearch.rank(item.name,query) then table.insert(matches,item) end
        end
        state.emoteSearch.sort(matches,query,true)
        for _,item in ipairs(matches) do createEmoteResult(item.id,item.name,nil,item.equipped,true) end
        status.Text=query=="" and librarySummary
            or (#matches>0 and ("Player emotes: "..#matches) or "No emotes match this filter.")
    end
    local function loadPlayerEmotes(query,openLibrary)
        local player=findPlayer(query)
        if not player then status.Text="Player not found in this server."; return false,status.Text end
        requestGeneration+=1
        local generation=requestGeneration
        state.playerEmoteBrowserResults=nil
        librarySummary=nil
        filterBox.Text=""
        if openLibrary then
            local meta=categoryMeta.Emotes
            local scroll=content
            if meta.body.Parent~=meta.wrapper then
                meta.revealDock(); scroll=meta.body.Parent
            else
                mainFrame.Visible=true
                minimized=false; content.Visible=true; mainResizeHandle.Visible=true
                mainFrame.Size=mainExpandedSize; minimizeBtn.Text="-"
                searchBox.Text=""; state.mainNavigation.select("Tools")
                meta.setOpen(true)
                if state.refreshLucidDock then state.refreshLucidDock() end
            end
            state.emoteModuleTabs.set("Player")
            task.defer(function()
                if not libraryHeading.Parent or not scroll.Parent or state.emoteModuleTabs.active~="Player" then return end
                local offset=libraryHeading.AbsolutePosition.Y-scroll.AbsolutePosition.Y+scroll.CanvasPosition.Y-6
                scroll.CanvasPosition=Vector2.new(0,math.max(0,offset))
            end)
        end
        if state.emoteModuleTabs.active=="Player" then
            emoteRequestGeneration+=1
            emoteLoading=false; emoteSearchButton.Text="Search"
            clearEmoteResults(); emoteResults.Parent=state.emoteModuleTabs.player
        end
        playerBox.Text=player.Name; loadButton.Text="Loading..."; status.Text="Loading "..player.Name.."'s emotes..."
        task.spawn(function()
            local results={}
            local byId={}
            local function isCurrent()
                return generation==requestGeneration and status.Parent~=nil
            end
            local function addItem(id,name,equipped)
                if id==nil then return false end
                local key=emoteFavoriteKey(id)
                if not key:match("^[1-9]%d*$") then return false end
                local label=type(name)=="string" and name~="" and name or nil
                local existing=byId[key]
                if existing then
                    if equipped then existing.equipped=true end
                    if label and existing.name=="Emote "..key then existing.name=label end
                else
                    local item={id=key,name=label or ("Emote "..key),equipped=equipped}
                    byId[key]=item; table.insert(results,item)
                end
                return true
            end
            local descriptionOk,description=pcall(function()
                return Players:GetHumanoidDescriptionFromUserIdAsync(player.UserId)
            end)
            if not isCurrent() then return end
            if descriptionOk and description then
                pcall(addAvatarEmotes,description,addItem)
            end
            if not isCurrent() then return end
            local count,problem=loadPublicInventory(player.UserId,addItem,isCurrent)
            if not isCurrent() then return end
            local inventorySource="public inventory"
            if player==LocalPlayer and (count==0 or problem) then
                problem=loadOwnInventory(addItem,isCurrent)
                if not problem then inventorySource="Roblox inventory" end
            end
            if not isCurrent() then return end
            state.playerEmoteBrowserResults=results
            local equippedCount=0
            for _,item in ipairs(results) do if item.equipped then equippedCount=equippedCount+1 end end
            local ownedCount=#results-equippedCount
            loadButton.Text="Load"
            librarySummary=string.format("%s — %d equipped, %d unequipped%s",player.Name,equippedCount,ownedCount,
                problem and (" | "..problem) or (" | "..inventorySource.." loaded"))
            status.Text=librarySummary
            if state.emoteModuleTabs.active=="Player" then renderPlayerEmotes() end
        end)
        return true,"Loading "..player.Name.."'s emotes"
    end
    state.loadPlayerEmoteLibrary=function(query) return loadPlayerEmotes(query,true) end
    state.emoteModuleTabs.PlayerButton.MouseButton1Click:Connect(function()
        state.emoteModuleTabs.set("Player"); emoteResults.Parent=state.emoteModuleTabs.player
        if state.playerEmoteBrowserResults then renderPlayerEmotes() end
    end)
    loadButton.MouseButton1Click:Connect(function() loadPlayerEmotes(playerBox.Text) end)
    playerBox.FocusLost:Connect(function(enterPressed) if enterPressed then loadPlayerEmotes(playerBox.Text) end end)
    state.emoteSearch.bind(filterBox,renderPlayerEmotes,function()
        return state.emoteModuleTabs.active=="Player" and state.playerEmoteBrowserResults~=nil
    end)
    state.emoteSearch.addClear(filterBox)
    currentSection=previousSection
end
state.initializePlayerEmoteBrowser()

local function showFavoriteEmotes()
    emoteRequestGeneration+=1
    emoteLoading=false; emoteSearchButton.Text="Search"
    emoteView="favorites"; clearEmoteResults()
    state.emoteModuleTabs.set("Favs"); emoteResults.Parent=state.emoteModuleTabs.favorites
    mainFavoriteSearchRow.Visible=true
    if mainFavoriteSearchBox.Text~=tostring(state.emoteFavoriteQuery or "") then mainFavoriteSearchBox.Text=tostring(state.emoteFavoriteQuery or "") end
    browseEmotesButton.BackgroundColor3=Color3.fromRGB(48,43,65)
    favoriteEmotesButton.BackgroundColor3=Color3.fromRGB(78,55,135)
    local favorites={}
    local query=tostring(state.emoteFavoriteQuery or ""):match("^%s*(.-)%s*$"):lower()
    for id,info in pairs(state.emoteFavorites or {}) do
        if type(info)=="table" then
            local normalizedId=tostring(info.id or id)
            local originalName=tostring(info.name or ("Emote "..normalizedId))
            local shown=tostring(state.emoteAliases[normalizedId] or originalName)
            if state.emoteSearch.rank(shown,query) or state.emoteSearch.rank(originalName,query) then
                table.insert(favorites,{id=normalizedId,name=originalName,sortName=shown:lower()})
            end
        end
    end
    table.sort(favorites,function(a,b)
        if a.sortName==b.sortName then return tostring(a.id)<tostring(b.id) end
        return a.sortName<b.sortName
    end)
    for _,info in ipairs(favorites) do createEmoteResult(info.id,info.name) end
    emoteStatus.Text=#favorites>0 and ("Favorite emotes: "..#favorites) or (query~="" and "No favorites match this search" or "No favorite emotes yet")
end
state.emoteModuleTabs.showMain=function(refreshContents)
    state.emoteModuleTabs.set("All"); emoteResults.Parent=state.emoteModuleTabs.main
    mainFavoriteSearchRow.Visible=false
    if refreshContents and emoteView~="browse" then
        emoteView="browse"; emoteQuery=emoteSearchBox.Text:match("^%s*(.-)%s*$")
        task.defer(function() if loadEmoteResults then loadEmoteResults(false) end end)
    end
end
browseEmotesButton.MouseButton1Click:Connect(function()
    state.emoteModuleTabs.showMain(false)
    emoteView="browse"; browseEmotesButton.BackgroundColor3=Color3.fromRGB(78,55,135)
    favoriteEmotesButton.BackgroundColor3=Color3.fromRGB(48,43,65)
    mainFavoriteSearchRow.Visible=false
    emoteQuery=emoteSearchBox.Text:match("^%s*(.-)%s*$"); loadEmoteResults(false)
end)
favoriteEmotesButton.MouseButton1Click:Connect(showFavoriteEmotes)
state.emoteModuleTabs.favoritesButton.MouseButton1Click:Connect(showFavoriteEmotes)
state.emoteSearch.submitFavorites=state.emoteSearch.bind(mainFavoriteSearchBox,function()
    state.emoteFavoriteQuery=mainFavoriteSearchBox.Text:match("^%s*(.-)%s*$"); showFavoriteEmotes()
end,function() return state.emoteModuleTabs.active=="Favs" end)
state.emoteSearch.addClear(mainFavoriteSearchBox)
mainFavoriteSearchButton.MouseButton1Click:Connect(state.emoteSearch.submitFavorites)
mainFavoriteSearchBox.FocusLost:Connect(function(enterPressed)
    if enterPressed then state.emoteSearch.submitFavorites() end
end)
loadEmoteResults=function(append)
    state.emoteModuleTabs.showMain(false)
    emoteView="browse"
    mainFavoriteSearchRow.Visible=false
    browseEmotesButton.BackgroundColor3=Color3.fromRGB(78,55,135)
    favoriteEmotesButton.BackgroundColor3=Color3.fromRGB(48,43,65)
    emoteLoading=true; emoteSearchButton.Text="Loading..."
    emoteStatus.Text="Searching..."
    emoteRequestGeneration=emoteRequestGeneration+1
    local generation=emoteRequestGeneration
    local requestQuery=emoteQuery
    if not append then emoteCursor=nil; emotePages=nil; clearEmoteResults() end
    local requestPages=emotePages
    local requestCursor=emoteCursor
    local completed=false
    local ok=false
    local data=nil
    local cacheKey=state.emoteSearch.normalize(requestQuery)
    -- Always fetch a fresh first page so cached results cannot lose pagination.
    task.spawn(function()
        ok,data=pcall(function()
            if append and requestPages then
                if requestPages.IsFinished then return {} end
                requestPages:AdvanceToNextPageAsync()
                return requestPages:GetCurrentPage()
            end
            if append and requestCursor and not requestPages then error("Continue HTTP catalog cursor") end
            local params=CatalogSearchParams.new()
            params.SearchKeyword=state.emoteSearch.normalize(requestQuery)
            params.AssetTypes={Enum.AvatarAssetType.EmoteAnimation}
            params.IncludeOffSale=false
            params.SalesTypeFilter=Enum.SalesTypeFilter.All
            params.SortType=Enum.CatalogSortType.Relevance
            params.Limit=math.clamp(tonumber(state.emoteResultLimit) or 30,10,30)
            requestPages=AvatarEditorService:SearchCatalogAsync(params)
            return requestPages:GetCurrentPage()
        end)
        if not ok then
            if generation~=emoteRequestGeneration then completed=true; return end
            requestPages=nil
            local url="https://catalog.roblox.com/v1/search/items/details?Category=12&Subcategory=39&IncludeNotForSale=false&salesTypeFilter=1&Limit="..math.clamp(tonumber(state.emoteResultLimit) or 30,10,30).."&SortType=0&SortAggregation=5"
            if requestQuery~="" then url=url.."&Keyword="..HttpService:UrlEncode(state.emoteSearch.normalize(requestQuery)) end
            if append and requestCursor then url=url.."&Cursor="..HttpService:UrlEncode(requestCursor) end
            local httpOk,body=pcall(function() return game:HttpGet(url,true) end)
            if httpOk and type(body)=="string" and body:sub(1,1)=="{" then
                local decodedOk,decoded=pcall(function() return HttpService:JSONDecode(body) end)
                if decodedOk and type(decoded)=="table" then
                    data=decoded.data; requestCursor=decoded.nextPageCursor; ok=type(data)=="table"
                end
            end
        end
        completed=true
    end)
    local started=os.clock()
    while not completed and os.clock()-started<12 and generation==emoteRequestGeneration do task.wait(0.1) end
    if generation~=emoteRequestGeneration then return end
    if state.emoteModuleTabs.active~="All" then
        emoteLoading=false; emoteSearchButton.Text="Search"; return
    end
    if not completed then
        emoteRequestGeneration+=1
        emoteLoading=false; emoteSearchButton.Text="Search"
        emoteStatus.Text="Catalog request timed out — try again"
        return
    end
    if ok and type(data)=="table" then
        emotePages=requestPages; emoteCursor=requestCursor
        local filtered={}
        local cacheItems={}
        for _,item in ipairs(data) do
            local id=item.Id or item.id or item.AssetId or item.assetId
            if id then
                local name=tostring(item.Name or item.name or ("Emote "..id))
                table.insert(cacheItems,{id=id,name=name})
                local category=state.emoteCategoryFilter or "All"
                local lower=name:lower()
                local matches=category=="All"
                    or (category=="Dance" and (lower:find("dance",1,true) or lower:find("shuffle",1,true)))
                    or (category=="Pose" and (lower:find("pose",1,true) or lower:find("stance",1,true)))
                    or (category=="Idle" and (lower:find("idle",1,true) or lower:find("sit",1,true)))
                    or (category=="Movement" and (lower:find("walk",1,true) or lower:find("run",1,true) or lower:find("move",1,true)))
                if matches then table.insert(filtered,{id=id,name=name}) end
            end
        end
        state.emoteSearch.sort(filtered,requestQuery)
        for _,item in ipairs(filtered) do createEmoteResult(item.id,item.name,nil,nil,true) end
        if not append then
            state.emoteSearchCache[cacheKey]={savedAt=os.time(),items=cacheItems}
            local cacheKeys={}; for key,entry in pairs(state.emoteSearchCache) do table.insert(cacheKeys,{key=key,time=tonumber(entry.savedAt) or 0}) end
            table.sort(cacheKeys,function(a,b) return a.time>b.time end)
            for index=13,#cacheKeys do state.emoteSearchCache[cacheKeys[index].key]=nil end
            -- Keep typing-related cache updates in memory, not synchronous file writes.
        end
        emoteStatus.Text=#filtered>0 and ("Found "..#filtered.." — click a name to play") or "No emotes matched this search/filter"
    else
        emoteStatus.Text="Catalog search unavailable: "..tostring(data or "unknown error")
    end
    emoteLoading=false; emoteSearchButton.Text="Search"
end
state.emoteSearch.submitCatalog=state.emoteSearch.bind(emoteSearchBox,function()
    emoteQuery=emoteSearchBox.Text:match("^%s*(.-)%s*$"); loadEmoteResults(false)
end,function() return state.emoteModuleTabs.active=="All" end,function()
    emoteRequestGeneration+=1
    emotePages=nil; emoteCursor=nil
    emoteLoading=false; emoteSearchButton.Text="Search"
end)
state.emoteSearch.addClear(emoteSearchBox)
emoteSearchButton.MouseButton1Click:Connect(state.emoteSearch.submitCatalog)
emoteSearchBox.FocusLost:Connect(function(enterPressed)
    if enterPressed then state.emoteSearch.submitCatalog() end
end)
local loadMoreEmotesButton=actionButton("Load More Emotes",function(button)
    if emoteLoading then return end
    if (emotePages and not emotePages.IsFinished) or emoteCursor then loadEmoteResults(true)
    else button.Text="No more results"; task.delay(1,function() if button.Parent then button.Text="Load More Emotes" end end) end
end)
loadMoreEmotesButton.Parent.LayoutOrder=emoteResults.LayoutOrder
emoteResults.LayoutOrder=nextOrder()
emoteSpeedRow.LayoutOrder=100000

state.initializeEmoteStudio=function(api)
    local function smallButton(parent,textValue,callback,color)
        local button=create("TextButton",{Size=UDim2.new(1,0,0,28),BackgroundColor3=color or Color3.fromRGB(52,47,70),
            BorderSizePixel=0,Text=textValue,TextColor3=Color3.fromRGB(235,230,245),TextSize=10,Font=Enum.Font.GothamSemibold,
            LayoutOrder=nextOrder(),Parent=parent})
        create("UICorner",{CornerRadius=UDim.new(0,6),Parent=button}); button.MouseButton1Click:Connect(function() callback(button) end); return button
    end
    local function speedControl(parent,withSlider,afterRow)
        local row=create("Frame",{Size=UDim2.new(1,0,0,withSlider and 52 or 30),BackgroundTransparency=1,
            LayoutOrder=nextOrder(),Parent=parent})
        if afterRow then
            local order=afterRow.LayoutOrder+1
            for _,sibling in ipairs(parent:GetChildren()) do
                if sibling:IsA("GuiObject") and sibling~=row and sibling.LayoutOrder>=order then
                    sibling.LayoutOrder+=1
                end
            end
            row.LayoutOrder=order
        end
        if withSlider then
            create("TextLabel",{Size=UDim2.new(1,-146,0,20),BackgroundTransparency=1,Text="Speed",
                TextColor3=Color3.fromRGB(220,215,230),TextSize=10,Font=Enum.Font.Gotham,
                TextXAlignment=Enum.TextXAlignment.Left,Parent=row})
            local box=create("TextBox",{Size=UDim2.new(0,42,0,20),Position=UDim2.new(1,-142,0,0),
                BackgroundTransparency=1,BorderSizePixel=0,Text=tostring(emoteSpeed),PlaceholderText="0-15",
                TextColor3=Color3.fromRGB(70,220,125),TextSize=10,Font=Enum.Font.GothamBold,ClearTextOnFocus=false,Parent=row})
            local reset=create("TextButton",{Size=UDim2.new(0,44,0,20),Position=UDim2.new(1,-44,0,0),
                BackgroundColor3=Color3.fromRGB(43,42,48),BorderSizePixel=0,Text="Reset",TextSize=9,
                TextColor3=Color3.fromRGB(205,200,215),Font=Enum.Font.Gotham,Parent=row})
            create("UICorner",{CornerRadius=UDim.new(0,5),Parent=reset})
            for _,step in ipairs({{"-",-0.5,-94},{"+",0.5,-70}}) do
                local button=create("TextButton",{Size=UDim2.new(0,20,0,20),Position=UDim2.new(1,step[3],0,0),
                    BackgroundColor3=Color3.fromRGB(43,42,48),BorderSizePixel=0,Text=step[1],TextSize=11,
                    TextColor3=Color3.fromRGB(205,200,215),Font=Enum.Font.GothamBold,Parent=row})
                create("UICorner",{CornerRadius=UDim.new(0,5),Parent=button})
                button.MouseButton1Click:Connect(function()
                    state.setEmotePlaybackSpeed(state.emoteSpeedStep(emoteSpeed+step[2]),true)
                end)
            end
            local slider=create("Frame",{Size=UDim2.new(1,-8,0,16),Position=UDim2.new(0,4,0,28),
                BackgroundTransparency=1,Active=true,Parent=row})
            local rail=create("Frame",{Size=UDim2.new(1,0,0,5),Position=UDim2.new(0,0,0.5,-2),
                BackgroundColor3=Color3.fromRGB(45,64,55),BorderSizePixel=0,Parent=slider})
            local fill=create("Frame",{Size=UDim2.new(emoteSpeed/15,0,1,0),BackgroundColor3=Color3.fromRGB(65,210,120),BorderSizePixel=0,Parent=rail})
            local knob=create("Frame",{Size=UDim2.new(0,14,0,14),AnchorPoint=Vector2.new(0.5,0.5),
                Position=UDim2.new(emoteSpeed/15,0,0.5,0),BackgroundColor3=Color3.fromRGB(245,245,245),BorderSizePixel=0,Parent=slider})
            for _,part in ipairs({rail,fill,knob}) do create("UICorner",{CornerRadius=UDim.new(1,0),Parent=part}) end
            table.insert(state.emoteSpeedViews,function(value)
                box.Text=tostring(value); fill.Size=UDim2.new(value/15,0,1,0); knob.Position=UDim2.new(value/15,0,0.5,0)
            end)
            local dragInput=nil
            local dragStartSpeed=nil
            local function update(input)
                local ratio=math.clamp((input.Position.X-slider.AbsolutePosition.X)/math.max(slider.AbsoluteSize.X,1),0,1)
                state.setEmotePlaybackSpeed(state.emoteSpeedStep(ratio*15))
            end
            slider.InputBegan:Connect(function(input)
                if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
                    dragInput=input; dragStartSpeed=state.emoteSpeed; update(input)
                end
            end)
            track(UserInputService.InputChanged:Connect(function(input)
                if dragInput and ((dragInput.UserInputType==Enum.UserInputType.MouseButton1 and input.UserInputType==Enum.UserInputType.MouseMovement) or input==dragInput) then update(input) end
            end))
            track(UserInputService.InputEnded:Connect(function(input)
                if input==dragInput then
                    dragInput=nil
                    state.setEmotePlaybackSpeed(state.emoteSpeed,true,dragStartSpeed)
                    dragStartSpeed=nil
                end
            end))
            box.FocusLost:Connect(function() state.setEmotePlaybackSpeed(box.Text,true) end)
            reset.MouseButton1Click:Connect(function() state.setEmotePlaybackSpeed(1,true) end)
            return
        end
        create("TextLabel",{Size=UDim2.new(1,-78,1,0),BackgroundTransparency=1,Text="Animation Speed",
            TextColor3=Color3.fromRGB(210,205,220),TextSize=10,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,Parent=row})
        local box=styledBox(row,{Size=UDim2.new(0,70,0,24),Position=UDim2.new(1,-70,0.5,-12),Text=tostring(state.emoteSpeed),PlaceholderText="0-15"})
        table.insert(state.emoteSpeedViews,function(value) box.Text=tostring(value) end)
        box.FocusLost:Connect(function()
            state.setEmotePlaybackSpeed(box.Text,true)
        end)
    end
    emoteSpeedRow.Visible=false
    speedControl(state.emoteModuleTabs.main,true,loadMoreEmotesButton.Parent)
    speedControl(state.emoteModuleTabs.player,true,currentSyncEmoteRow)

    -- CUSTOM
    currentSection=state.emoteModuleTabs.custom
    createToggle("Local Reanimation",nextOrder(),false,function(on)
        local ok,message=state.customKeyframeApi.setReanimation(on)
        emoteStatus.Text=message or (on and "Local reanimation ready" or "Local reanimation disabled")
        if on and not ok then
            notifyLucid("Local Reanimation failed",message,Color3.fromRGB(225,75,90))
            task.defer(function()
                local setter=toggleRegistry["Local Reanimation"]
                if setter and activeFeatures["Local Reanimation"] then setter(false) end
                state.customReanimationStatus=message; emoteStatus.Text=message
            end)
        elseif on then notifyLucid("Local Reanimation",message,Color3.fromRGB(75,210,120)) end
    end)
    local customSearchRow=rowFrame(nextOrder(),28)
    local customSearch=styledBox(customSearchRow,{Size=UDim2.new(1,0,0,26),Text="",PlaceholderText="Search custom animations..."})
    local customNameRow=rowFrame(nextOrder(),28)
    local customName=styledBox(customNameRow,{Size=UDim2.new(1,0,0,26),Text="",PlaceholderText="Animation name..."})
    local customIdRow=rowFrame(nextOrder(),28)
    local customId=styledBox(customIdRow,{Size=UDim2.new(1,-72,0,26),Text="",PlaceholderText="Legacy animation ID (optional)..."})
    local customAdd=create("TextButton",{Size=UDim2.new(0,64,0,26),Position=UDim2.new(1,-64,0,0),BackgroundColor3=Color3.fromRGB(48,115,62),
        BorderSizePixel=0,Text="Add",TextColor3=Color3.new(1,1,1),TextSize=10,Font=Enum.Font.GothamSemibold,Parent=customIdRow})
    create("UICorner",{CornerRadius=UDim.new(0,6),Parent=customAdd})
    local customCodeRow=rowFrame(nextOrder(),112)
    local customCode=styledBox(customCodeRow,{Size=UDim2.new(1,0,0,108),Text="",PlaceholderText="Paste KeyframeSequence code here...",
        MultiLine=true,TextWrapped=false,TextXAlignment=Enum.TextXAlignment.Left,TextYAlignment=Enum.TextYAlignment.Top,
        ClearTextOnFocus=false})
    local customCodeAddRow=rowFrame(nextOrder(),30)
    local customCodeAdd=create("TextButton",{Size=UDim2.new(0,112,0,26),Position=UDim2.new(0.5,-56,0,0),
        BackgroundColor3=Color3.fromRGB(48,115,62),BorderSizePixel=0,Text="Add Keyframes",
        TextColor3=Color3.new(1,1,1),TextSize=10,Font=Enum.Font.GothamSemibold,Parent=customCodeAddRow})
    create("UICorner",{CornerRadius=UDim.new(0,6),Parent=customCodeAdd})
    local customList=create("ScrollingFrame",{Size=UDim2.new(1,0,0,180),CanvasSize=UDim2.new(),AutomaticCanvasSize=Enum.AutomaticSize.Y,
        BackgroundTransparency=0.35,BackgroundColor3=Color3.fromRGB(25,24,34),BorderSizePixel=0,ScrollBarThickness=3,
        LayoutOrder=nextOrder(),Parent=currentSection})
    create("UICorner",{CornerRadius=UDim.new(0,6),Parent=customList}); create("UIListLayout",{Padding=UDim.new(0,4),Parent=customList})
    local activeCustomKey=nil
    local activeCustomDirection=0
    local updateCustomSpeedAccent=function() end
    local function initializeCustomSpeedControl()
        local speedRow=rowFrame(nextOrder(),52)
        create("TextLabel",{Size=UDim2.new(1,-146,0,20),BackgroundTransparency=1,Text="Speed",
            TextColor3=Color3.fromRGB(220,215,230),TextSize=10,Font=Enum.Font.Gotham,
            TextXAlignment=Enum.TextXAlignment.Left,Parent=speedRow})
        local speedBox=create("TextBox",{Size=UDim2.new(0,42,0,20),Position=UDim2.new(1,-142,0,0),
            BackgroundTransparency=1,BorderSizePixel=0,Text=tostring(math.clamp(tonumber(state.customEmoteSpeed) or 1,0,15)),
            PlaceholderText="0-15",TextColor3=Color3.fromRGB(70,220,125),PlaceholderColor3=Color3.fromRGB(105,150,120),
            TextSize=10,Font=Enum.Font.GothamBold,ClearTextOnFocus=false,Parent=speedRow})
        local reset=create("TextButton",{Size=UDim2.new(0,44,0,20),Position=UDim2.new(1,-44,0,0),
            BackgroundColor3=Color3.fromRGB(43,42,48),BackgroundTransparency=0.15,BorderSizePixel=0,Text="Reset",
            TextColor3=Color3.fromRGB(205,200,215),TextSize=9,Font=Enum.Font.Gotham,Parent=speedRow})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=reset})
        local slider=create("Frame",{Size=UDim2.new(1,-8,0,16),Position=UDim2.new(0,4,0,28),
            BackgroundTransparency=1,BorderSizePixel=0,Active=true,Parent=speedRow})
        local rail=create("Frame",{Size=UDim2.new(1,0,0,5),Position=UDim2.new(0,0,0.5,-2),
            BackgroundColor3=Color3.fromRGB(45,64,55),BorderSizePixel=0,Parent=slider})
        create("UICorner",{CornerRadius=UDim.new(1,0),Parent=rail})
        local fill=create("Frame",{Size=UDim2.new(0,0,1,0),BackgroundColor3=Color3.fromRGB(65,210,120),
            BorderSizePixel=0,Parent=rail})
        create("UICorner",{CornerRadius=UDim.new(1,0),Parent=fill})
        local knob=create("Frame",{Size=UDim2.new(0,14,0,14),AnchorPoint=Vector2.new(0.5,0.5),
            Position=UDim2.new(0,0,0.5,0),BackgroundColor3=Color3.fromRGB(245,245,245),BorderSizePixel=0,Parent=slider})
        create("UICorner",{CornerRadius=UDim.new(1,0),Parent=knob})
        local dragging=false
        updateCustomSpeedAccent=function()
            fill.BackgroundColor3=activeCustomDirection==-1 and Color3.fromRGB(215,60,82) or Color3.fromRGB(65,210,120)
        end
        local function setSpeed(value,persist)
            value=math.clamp(tonumber(value) or state.customEmoteSpeed or 1,0,15)
            state.customEmoteSpeed=value; speedBox.Text=tostring(value)
            local ratio=value/15
            fill.Size=UDim2.new(ratio,0,1,0); knob.Position=UDim2.new(ratio,0,0.5,0)
            local trackItem=api.getTrack()
            if trackItem and activeCustomDirection~=0 then pcall(function() trackItem:AdjustSpeed(activeCustomDirection*value) end) end
            if persist then saveGlobalEmoteFavorites() end
        end
        for _,step in ipairs({{"-",-0.5,-94},{"+",0.5,-70}}) do
            local button=create("TextButton",{Size=UDim2.new(0,20,0,20),Position=UDim2.new(1,step[3],0,0),
                BackgroundColor3=Color3.fromRGB(43,42,48),BorderSizePixel=0,Text=step[1],TextSize=11,
                TextColor3=Color3.fromRGB(205,200,215),Font=Enum.Font.GothamBold,Parent=speedRow})
            create("UICorner",{CornerRadius=UDim.new(0,5),Parent=button})
            button.MouseButton1Click:Connect(function() setSpeed(state.emoteSpeedStep((tonumber(state.customEmoteSpeed) or 1)+step[2]),true) end)
        end
        local function setFromInput(input)
            local ratio=math.clamp((input.Position.X-slider.AbsolutePosition.X)/math.max(slider.AbsoluteSize.X,1),0,1)
            setSpeed(state.emoteSpeedStep(ratio*15),false)
        end
        slider.InputBegan:Connect(function(input)
            if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
                dragging=true; setFromInput(input)
            end
        end)
        track(UserInputService.InputChanged:Connect(function(input)
            if dragging and (input.UserInputType==Enum.UserInputType.MouseMovement or input.UserInputType==Enum.UserInputType.Touch) then setFromInput(input) end
        end))
        track(UserInputService.InputEnded:Connect(function(input)
            if dragging and (input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch) then
                dragging=false; saveGlobalEmoteFavorites()
            end
        end))
        speedBox.FocusLost:Connect(function() setSpeed(speedBox.Text,true) end)
        reset.MouseButton1Click:Connect(function() setSpeed(1,true) end)
        setSpeed(state.customEmoteSpeed,false); updateCustomSpeedAccent()
    end
    initializeCustomSpeedControl()
    local pendingCustomBind=nil
    local refreshCustom
    local function clearCustomPlayback()
        activeCustomKey=nil; activeCustomDirection=0
        updateCustomSpeedAccent()
        if refreshCustom then refreshCustom() end
    end
    state.customPlaybackApi={onStopped=clearCustomPlayback}
    addCleanup(function() if state.customPlaybackApi and state.customPlaybackApi.onStopped==clearCustomPlayback then state.customPlaybackApi=nil end end)
    local function playCustom(entry,direction)
        local item=entry.item
        direction=direction==-1 and -1 or 1
        if activeCustomKey==entry.key and activeCustomDirection==direction then
            stopEmote(); emoteStatus.Text="Custom animation stopped: "..tostring(item.name); return true
        end
        if item.type=="keyframes" and item.code then
            local sequence,message=state.decodeCustomKeyframeCode(item.code)
            if not sequence then emoteStatus.Text="Custom error: "..tostring(message); return false,message end
            stopEmote()
            local ok,playError=state.customKeyframeApi.play(sequence,function() return state.customEmoteSpeed end,function() return direction==-1 end)
            if not ok then emoteStatus.Text="Custom error: "..tostring(playError); return false,playError end
        else
            local ok=api.play(item.id,item.name)
            if not ok then return false,"Animation could not be played" end
            task.spawn(function()
                local track=api.getTrack()
                if track then
                    local deadline=os.clock()+1.5
                    while direction==-1 and track.Length<=0 and os.clock()<deadline do RunService.Heartbeat:Wait() end
                    if activeCustomKey==entry.key and activeCustomDirection==direction and api.getTrack()==track then
                        if direction==-1 then track.TimePosition=math.max(track.Length-0.001,0) end
                        track:AdjustSpeed(direction*state.customEmoteSpeed)
                    end
                end
            end)
        end
        activeCustomKey=entry.key; activeCustomDirection=direction
        state.customPlaybackDirection=direction
        updateCustomSpeedAccent()
        emoteStatus.Text=(direction==-1 and "Animation Reversed: " or "Animation Forward: ")..tostring(item.name)
        refreshCustom()
        return true
    end
    state.playCustomCollectionItem=function(key)
        local item=state.emoteCustoms[key]
        if type(item)~="table" then return false,"This custom emote is no longer in your library" end
        return playCustom({key=key,item=item},1)
    end
    addCleanup(function() state.playCustomCollectionItem=nil end)
    refreshCustom=function()
        for _,child in ipairs(customList:GetChildren()) do if child:IsA("GuiObject") then child:Destroy() end end
        local query=customSearch.Text:lower(); local items={}
        for key,item in pairs(state.emoteCustoms) do
            if query=="" or tostring(item.name):lower():find(query,1,true) then table.insert(items,{key=key,item=item}) end
        end
        table.sort(items,function(a,b)
            if (a.item.favorite==true)~=(b.item.favorite==true) then return a.item.favorite==true end
            return tostring(a.item.name):lower()<tostring(b.item.name):lower()
        end)
        for _,entry in ipairs(items) do
            local item=entry.item
            local row=create("Frame",{Size=UDim2.new(1,-4,0,30),BackgroundTransparency=1,Parent=customList})
            local isActive=activeCustomKey==entry.key
            local playColor=isActive and (activeCustomDirection==-1 and Color3.fromRGB(112,38,52) or Color3.fromRGB(38,105,65)) or Color3.fromRGB(43,39,57)
            local play=create("TextButton",{Size=UDim2.new(1,-144,0,28),BackgroundColor3=playColor,BorderSizePixel=0,
                Text=tostring(item.name),TextColor3=Color3.fromRGB(230,225,240),TextSize=10,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd,Parent=row})
            create("UIPadding",{PaddingLeft=UDim.new(0,8),Parent=play})
            local reversing=isActive and activeCustomDirection==-1
            local reverse=create("TextButton",{Size=UDim2.new(0,26,0,26),Position=UDim2.new(1,-140,0,1),
                BackgroundColor3=reversing and Color3.fromRGB(125,42,55) or Color3.fromRGB(35,32,45),BackgroundTransparency=reversing and 0.15 or 0.55,
                BorderSizePixel=0,Text="<<",TextColor3=reversing and Color3.fromRGB(255,225,230) or Color3.fromRGB(180,175,195),TextSize=10,Font=Enum.Font.GothamBold,Parent=row})
            local favorite=create("TextButton",{Size=UDim2.new(0,26,0,28),Position=UDim2.new(1,-112,0,0),BackgroundTransparency=1,
                BorderSizePixel=0,Text=item.favorite and "★" or "☆",TextColor3=item.favorite and Color3.fromRGB(255,215,55) or Color3.fromRGB(180,175,195),TextSize=17,Font=Enum.Font.GothamBold,Parent=row})
            local bind=create("TextButton",{Size=UDim2.new(0,26,0,28),Position=UDim2.new(1,-84,0,0),BackgroundTransparency=1,
                BorderSizePixel=0,Text=item.keybind or "⌨",TextColor3=Color3.fromRGB(180,175,195),TextSize=item.keybind and 8 or 14,Font=Enum.Font.GothamSemibold,Parent=row})
            local context=create("TextButton",{Size=UDim2.new(0,26,0,28),Position=UDim2.new(1,-56,0,0),BackgroundColor3=Color3.fromRGB(40,36,52),
                BorderSizePixel=0,Text="...",TextColor3=Color3.fromRGB(210,200,230),TextSize=13,Font=Enum.Font.GothamBold,Parent=row})
            create("UICorner",{CornerRadius=UDim.new(0,5),Parent=context})
            local function openContext()
                if state.openEmoteContextMenu then state.openEmoteContextMenu({customKey=entry.key,name=item.name},context) end
            end
            context.MouseButton1Click:Connect(openContext)
            play.MouseButton2Click:Connect(openContext)
            local remove=create("TextButton",{Size=UDim2.new(0,26,0,24),Position=UDim2.new(1,-27,0,2),BackgroundColor3=Color3.fromRGB(85,45,55),
                BorderSizePixel=0,Text="X",TextColor3=Color3.fromRGB(240,180,190),TextSize=10,Font=Enum.Font.GothamBold,Parent=row})
            create("UICorner",{CornerRadius=UDim.new(0,5),Parent=play}); create("UICorner",{CornerRadius=UDim.new(0,5),Parent=reverse}); create("UICorner",{CornerRadius=UDim.new(0,5),Parent=remove})
            play.MouseButton1Click:Connect(function() playCustom(entry,1) end)
            reverse.MouseButton1Click:Connect(function() playCustom(entry,-1) end)
            favorite.MouseButton1Click:Connect(function() item.favorite=not item.favorite; saveGlobalEmoteFavorites(); refreshCustom() end)
            bind.MouseButton1Click:Connect(function() pendingCustomBind=entry; bind.Text="..." end)
            remove.MouseButton1Click:Connect(function()
                if activeCustomKey==entry.key then stopEmote() end
                state.emoteCustoms[entry.key]=nil; saveGlobalEmoteFavorites(); refreshCustom()
            end)
        end
    end
    customAdd.MouseButton1Click:Connect(function()
        local id=tonumber(customId.Text:match("(%d+)") or "")
        local name=customName.Text:match("^%s*(.-)%s*$")
        if not id or name=="" then customId.Text="Valid name + ID required"; return end
        state.emoteCustoms[tostring(id)]={id=id,name=name}; customName.Text=""; customId.Text=""; saveGlobalEmoteFavorites(); refreshCustom()
    end)
    customCodeAdd.MouseButton1Click:Connect(function()
        local name=customName.Text:match("^%s*(.-)%s*$")
        local sequence,message=state.decodeCustomKeyframeCode(customCode.Text)
        if not sequence then customCodeAdd.Text="Invalid code"; emoteStatus.Text="Custom error: "..tostring(message); task.delay(1.2,function() if customCodeAdd.Parent then customCodeAdd.Text="Add Keyframes" end end); return end
        if name=="" then name=tostring(sequence.EmbeddedName or ""):match("^%s*(.-)%s*$") end
        if name=="" then customCodeAdd.Text="Name required"; task.delay(1,function() if customCodeAdd.Parent then customCodeAdd.Text="Add Keyframes" end end); return end
        local key="keyframes:"..name:lower()
        state.emoteCustoms[key]={type="keyframes",name=name,code=customCode.Text}
        customName.Text=""; customCode.Text=""; saveGlobalEmoteFavorites(); refreshCustom()
        customCodeAdd.Text="Added"; task.delay(1,function() if customCodeAdd.Parent then customCodeAdd.Text="Add Keyframes" end end)
    end)
    track(UserInputService.InputBegan:Connect(function(input,processed)
        if pendingCustomBind then
            if input.UserInputType~=Enum.UserInputType.Keyboard or input.KeyCode==Enum.KeyCode.Unknown then return end
            pendingCustomBind.item.keybind=input.KeyCode==Enum.KeyCode.Escape and nil or input.KeyCode.Name
            pendingCustomBind=nil; saveGlobalEmoteFavorites(); refreshCustom(); return
        end
        if processed or UserInputService:GetFocusedTextBox() then return end
        for key,item in pairs(state.emoteCustoms) do
            if item.keybind and input.KeyCode==Enum.KeyCode[item.keybind] then playCustom({key=key,item=item},1); break end
        end
    end))
    customSearch:GetPropertyChangedSignal("Text"):Connect(refreshCustom); refreshCustom()

    -- STATES
    currentSection=state.emoteModuleTabs.states
    local statesStatus=create("TextLabel",{Size=UDim2.new(1,0,0,22),BackgroundTransparency=1,Text="Custom states ready",
        TextColor3=Color3.fromRGB(155,190,165),TextSize=10,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,
        TextWrapped=true,AutomaticSize=Enum.AutomaticSize.Y,
        LayoutOrder=nextOrder(),Parent=currentSection})
    local stateLabels,stateSpeedBoxes={},{}
    local refreshStatePresets
    local stateOriginals,appliedBySlot={},{}
    local individualStates,slotRequests={},{}
    local stateRevision=0
    local boundAnimator,stateTrackConnection
    local loadedStateClips={}
    local animationSlots={
        {key="Idle",folder="idle",preferred="Animation1"},
        {key="Idle2",label="Idle 2",folder="idle",preferred="Animation2",exact=true},
        {key="Walk",folder="walk"},
        {key="Run",folder="run"},
        {key="Jump",folder="jump"},
        {key="Fall",folder="fall"},
        {key="Climb",folder="climb"},
        {key="Swim",folder="swim"},
        {key="SwimIdle",label="Swim Idle",folder="swimidle"},
    }
    local function findStateAnimation(animate,slot)
        local folder=animate and animate:FindFirstChild(slot.folder)
        if not folder then return end
        local preferred=slot.preferred and folder:FindFirstChild(slot.preferred)
        if preferred and preferred:IsA("Animation") then return preferred end
        if slot.exact then return end
        if folder:IsA("Animation") then return folder end
        for _,animation in ipairs(folder:GetDescendants()) do
            if animation:IsA("Animation") and (slot.key~="Idle" or animation.Name~="Animation2") then
                return animation
            end
        end
    end
    local function capturePlayerStates(player)
        local animate=player.Character and player.Character:FindFirstChild("Animate")
        if not animate then return nil,"That player's Animate rig is unavailable" end
        local animations,speeds={},{}
        for _,slot in ipairs(animationSlots) do
            local animation=findStateAnimation(animate,slot)
            local id=animation and emoteFavoriteKey(animation.AnimationId)
            if id and id:match("^[1-9]%d*$") then
                animations[slot.key]=id
                speeds[slot.key]=1
            end
        end
        if not next(animations) then return nil,"No movement animations were visible on that avatar" end
        return {animations=animations,speeds=speeds}
    end
    local function stateAssetId(value)
        local id=emoteFavoriteKey(value)
        if id and id:match("^[1-9]%d*$") then return id end
        if type(value)~="string" then return end
        local url=value:lower():match("^%s*(.-)%s*$")
        id=url:match("^https?://www%.roblox%.com/catalog/([1-9]%d*)[/%?#]")
            or url:match("^https?://www%.roblox%.com/catalog/([1-9]%d*)$")
        return id,id~=nil
    end
    local function loadableStateClip(animator,id,isCurrent)
        if loadedStateClips[id] then return true end
        local animation=Instance.new("Animation")
        animation.AnimationId="rbxassetid://"..id
        local ok,probe=pcall(animator.LoadAnimation,animator,animation)
        local ready=false
        if ok and probe then
            local deadline=os.clock()+3
            while isCurrent() and probe.Length==0 and os.clock()<deadline do RunService.Heartbeat:Wait() end
            ready=isCurrent() and probe.Length>0
            probe:Destroy()
        end
        animation:Destroy()
        if ready then loadedStateClips[id]=true end
        return ready
    end
    local function resolveStateClip(animator,humanoid,id,isCatalogEmote,isCurrent)
        local clipId=state.emoteClipIds[id]
        if not clipId and not isCatalogEmote and not loadedStateClips[id] then
            local infoOk,info=pcall(function()
                return game:GetService("MarketplaceService"):GetProductInfoAsync(tonumber(id),Enum.InfoType.Asset)
            end)
            if not isCurrent() then return end
            isCatalogEmote=infoOk and info and info.AssetTypeId==Enum.AssetType.EmoteAnimation.Value
        end
        if not clipId and not isCatalogEmote then
            if loadableStateClip(animator,id,isCurrent) then return id end
            return nil,"Roblox couldn't load this animation"
        end
        if humanoid.RigType==Enum.HumanoidRigType.R6 then return nil,"requires R15" end
        if not clipId then
            local ok,asset=pcall(function() return game:GetService("InsertService"):LoadAsset(tonumber(id)) end)
            if not ok or not asset then return nil,"Roblox couldn't open this emote. If it plays in All, play it once and retry Set." end
            -- Inspect the permitted emote asset without parenting it or running its contents.
            local animation=asset:IsA("Animation") and asset or asset:FindFirstChildWhichIsA("Animation",true)
            clipId=animation and stateAssetId(animation.AnimationId)
            asset:Destroy()
        end
        if isCurrent() and clipId and clipId~=id and loadableStateClip(animator,clipId,isCurrent) then
            state.emoteClipIds[id]=clipId
            return clipId
        end
        return nil,"Roblox couldn't load the emote's animation"
    end
    local function applyStateTrackSettings(animationTrack)
        local applied=stateOriginals[animationTrack.Animation]
        if not applied then return end
        animationTrack.Looped=applied.slot.key~="Jump"
        animationTrack:AdjustSpeed(tonumber(state.emoteStateSpeeds[applied.slot.key]) or 1)
    end
    local function bindStateAnimator(animator)
        if boundAnimator==animator then return end
        if stateTrackConnection then stateTrackConnection:Disconnect(); stateTrackConnection=nil end
        boundAnimator=animator
        table.clear(loadedStateClips)
        if animator then stateTrackConnection=animator.AnimationPlayed:Connect(applyStateTrackSettings) end
    end
    local function restoreSlot(key)
        local applied=appliedBySlot[key]
        if not applied then return end
        stateOriginals[applied.animation]=nil
        appliedBySlot[key]=nil
        if applied.animation.Parent then applied.animation.AnimationId=applied.original end
    end
    local function restoreStates()
        stateRevision+=1
        table.clear(slotRequests)
        bindStateAnimator(nil)
        for key in pairs(appliedBySlot) do restoreSlot(key) end
    end
    local function applySlot(slot,done)
        local key=slot.key
        local value=individualStates[key] or (state.emotePresetEnabled and state.emoteStateAnimations[key])
        local request={}
        slotRequests[key]=request
        if not value or value=="" then
            restoreSlot(key)
            done(nil)
            return
        end
        local id,isCatalogEmote=stateAssetId(value)
        if not id then restoreSlot(key); done(false,"invalid animation ID"); return end
        local character=LocalPlayer.Character
        local animate=character and character:FindFirstChild("Animate")
        local humanoid=character and character:FindFirstChildOfClass("Humanoid")
        local animator=humanoid and humanoid:FindFirstChildOfClass("Animator")
        if not animate or not animator then done(false,"character animations unavailable"); return end
        local animation=findStateAnimation(animate,slot)
        if not animation then restoreSlot(key); done(false,"slot unavailable on this rig"); return end
        bindStateAnimator(animator)
        local function isCurrent()
            return slotRequests[key]==request and screenGui.Parent and character==LocalPlayer.Character and animator.Parent==humanoid
        end
        task.defer(function()
            if not isCurrent() then return end
            local ok,clipId,reason=pcall(resolveStateClip,animator,humanoid,id,isCatalogEmote,isCurrent)
            if not isCurrent() then return end
            if not ok or not clipId or not animation.Parent then
                restoreSlot(key)
                done(false,ok and reason or "animation unavailable")
                return
            end
            local applied=appliedBySlot[key]
            if not applied or applied.animation~=animation then
                restoreSlot(key)
                applied={animation=animation,slot=slot,original=animation.AnimationId}
                appliedBySlot[key]=applied
                stateOriginals[animation]=applied
            end
            local contentId="rbxassetid://"..clipId
            if animation.AnimationId~=contentId then animation.AnimationId=contentId end
            done(true)
        end)
    end
    local function applyStates(onlySlot,notify)
        stateRevision+=1
        local revision=stateRevision
        statesStatus.Text="Checking state animations…"
        if onlySlot then
            local name=onlySlot.label or onlySlot.key
            applySlot(onlySlot,function(ok,reason)
                local message=ok and (name.." animation set") or (name.." uses its default animation")
                if reason then message..=" — "..reason end
                if revision==stateRevision then statesStatus.Text=message end
                if notify then notifyLucid("Emote state",message,
                    ok and Color3.fromRGB(75,210,120) or Color3.fromRGB(235,175,70)) end
            end)
            return
        end
        local remaining,appliedCount,failed=#animationSlots,0,{}
        for _,slot in ipairs(animationSlots) do
            applySlot(slot,function(ok,reason)
                if ok then appliedCount+=1 end
                if ok==false then table.insert(failed,(slot.label or slot.key)..(reason and (" ("..reason..")") or "")) end
                remaining-=1
                if remaining==0 and revision==stateRevision then
                    statesStatus.Text="State animations applied: "..appliedCount
                    if #failed>0 then statesStatus.Text..=" | Using defaults for "..table.concat(failed,", ") end
                end
            end)
        end
    end
    local function refreshSlotLabel(slot)
        local id=stateAssetId(state.emoteStateAnimations[slot.key])
        stateLabels[slot.key].Text=(slot.label or slot.key)..": "..(id or "Default")
    end
    local function setIndividualState(slot,value,notify)
        local id,isCatalogEmote=stateAssetId(value)
        if not id then return false end
        local savedValue=isCatalogEmote and ("https://www.roblox.com/catalog/"..id) or id
        individualStates[slot.key]=savedValue
        state.emoteStateAnimations[slot.key]=savedValue
        refreshSlotLabel(slot)
        saveGlobalEmoteFavorites()
        applyStates(slot,notify)
        return true
    end
    local function revertIndividualState(slot)
        individualStates[slot.key]=nil
        state.emoteStateAnimations[slot.key]=""
        state.emoteStateSpeeds[slot.key]=1
        refreshSlotLabel(slot)
        stateSpeedBoxes[slot.key].Text="1.0"
        saveGlobalEmoteFavorites()
        applyStates(slot)
    end
    local function getStateItemValue(item)
        if item.customKey then
            local custom=state.emoteCustoms[item.customKey]
            if custom and custom.type~="keyframes" then return custom.id end
        elseif item.isCatalogEmote and item.id then
            return "https://www.roblox.com/catalog/"..item.id
        else
            return item.id
        end
    end
    state.emoteStatesApi={
        slots=animationSlots,
        getItemValue=getStateItemValue,
        setItem=function(slot,item)
            if not setIndividualState(slot,getStateItemValue(item),true) then
                notifyLucid("Emote state","This emote has no animation asset ID",Color3.fromRGB(235,175,70))
            end
        end,
    }
    local function loadStateValues(preset)
        state.emoteStateAnimations=table.clone(preset.animations or {})
        state.emoteStateSpeeds=table.clone(preset.speeds or {})
        for _,slot in ipairs(animationSlots) do
            refreshSlotLabel(slot)
            stateSpeedBoxes[slot.key].Text=string.format("%.1f",tonumber(state.emoteStateSpeeds[slot.key]) or 1)
        end
    end
    local _,_,setPresetAnimationsEnabled=createToggle("Enable Preset Animations",nextOrder(),false,function(on)
        state.emotePresetEnabled=on
        table.clear(individualStates)
        if on then applyStates()
        else restoreStates(); statesStatus.Text="Custom states ready" end
    end)
    local copyRow=rowFrame(nextOrder(),30)
    local playerNameBox=styledBox(copyRow,{Size=UDim2.new(1,-122,0,26),Text="",PlaceholderText="Player name"})
    local copyStatesButton=create("TextButton",{Size=UDim2.fromOffset(52,26),Position=UDim2.new(1,-116,0,0),
        BackgroundColor3=Color3.fromRGB(55,75,105),BorderSizePixel=0,Text="Copy",
        TextColor3=Color3.new(1,1,1),TextSize=10,Font=Enum.Font.GothamSemibold,Parent=copyRow})
    local applyStatesButton=create("TextButton",{Size=UDim2.fromOffset(58,26),Position=UDim2.new(1,-58,0,0),
        BackgroundColor3=Color3.fromRGB(48,105,62),BorderSizePixel=0,Text="Apply",
        TextColor3=Color3.new(1,1,1),TextSize=10,Font=Enum.Font.GothamSemibold,Parent=copyRow})
    create("UICorner",{CornerRadius=UDim.new(0,6),Parent=copyStatesButton})
    create("UICorner",{CornerRadius=UDim.new(0,6),Parent=applyStatesButton})
    local saveRow=rowFrame(nextOrder(),30)
    local presetNameBox=styledBox(saveRow,{Size=UDim2.new(1,-82,0,26),Text="",PlaceholderText="Preset name"})
    local saveStatesButton=create("TextButton",{Size=UDim2.fromOffset(76,26),Position=UDim2.new(1,-76,0,0),
        BackgroundColor3=Color3.fromRGB(55,75,105),BorderSizePixel=0,Text="Save Preset",
        TextColor3=Color3.new(1,1,1),TextSize=10,Font=Enum.Font.GothamSemibold,Parent=saveRow})
    create("UICorner",{CornerRadius=UDim.new(0,6),Parent=saveStatesButton})
    local function copyPlayerStates(name,applyNow)
        local player=findEmoteSyncPlayer(name:match("^%s*(.-)%s*$"):gsub("^@",""))
        if not player then
            statesStatus.Text="Enter another player in this server"
            return false,statesStatus.Text
        end
        local copied,problem=capturePlayerStates(player)
        if not copied then statesStatus.Text=problem; return false,problem end
        loadStateValues(copied)
        playerNameBox.Text=player.Name
        presetNameBox.PlaceholderText=player.Name.." animations"
        if applyNow or state.emotePresetEnabled then setPresetAnimationsEnabled(true,true)
        else statesStatus.Text="Copied from @"..player.Name.." — press Apply" end
        return true,"Copied states from @"..player.Name
    end
    state.copyAndApplyPlayerStates=function(name) return copyPlayerStates(name,true) end
    local function saveCurrentStates()
        local name=presetNameBox.Text:match("^%s*(.-)%s*$")
        if name=="" then statesStatus.Text="Enter a name to save a preset"; return end
        state.emoteStatePresets[name]={animations=table.clone(state.emoteStateAnimations),speeds=table.clone(state.emoteStateSpeeds)}
        if refreshStatePresets then refreshStatePresets() end
        presetNameBox.Text=""
        local saved=saveGlobalEmoteFavorites()
        statesStatus.Text=(saved and "Saved preset: " or "Session-only preset: ")..name
    end
    copyStatesButton.Activated:Connect(function() copyPlayerStates(playerNameBox.Text) end)
    playerNameBox.FocusLost:Connect(function(enterPressed) if enterPressed then copyPlayerStates(playerNameBox.Text) end end)
    applyStatesButton.Activated:Connect(function() setPresetAnimationsEnabled(true,true) end)
    saveStatesButton.Activated:Connect(saveCurrentStates)
    presetNameBox.FocusLost:Connect(function(enterPressed) if enterPressed then saveCurrentStates() end end)
    for _,slot in ipairs(animationSlots) do
        local stateName=slot.key
        if state.emoteStateAnimations[stateName]==nil then state.emoteStateAnimations[stateName]="" end
        if state.emoteStateSpeeds[stateName]==nil then state.emoteStateSpeeds[stateName]=1 end
        local label=create("TextLabel",{Size=UDim2.new(1,0,0,22),BackgroundTransparency=1,Text="",TextTruncate=Enum.TextTruncate.AtEnd,
            TextColor3=Color3.fromRGB(210,205,220),TextSize=10,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,
            LayoutOrder=nextOrder(),Parent=currentSection})
        stateLabels[stateName]=label
        refreshSlotLabel(slot)
        local speedRow=rowFrame(nextOrder(),26)
        create("TextLabel",{Size=UDim2.new(0,38,1,0),BackgroundTransparency=1,Text="Spd:",TextColor3=Color3.fromRGB(170,165,185),
            TextSize=9,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,Parent=speedRow})
        local stateSpeedBox=styledBox(speedRow,{Size=UDim2.new(0,62,0,22),Position=UDim2.new(1,-62,0.5,-11),
            Text=string.format("%.1f",tonumber(state.emoteStateSpeeds[stateName]) or 1),PlaceholderText="0.1-5"})
        stateSpeedBoxes[stateName]=stateSpeedBox
        stateSpeedBox.FocusLost:Connect(function()
            state.emoteStateSpeeds[stateName]=math.clamp(tonumber(stateSpeedBox.Text) or 1,0.1,5)
            stateSpeedBox.Text=string.format("%.1f",state.emoteStateSpeeds[stateName]); saveGlobalEmoteFavorites()
        end)
        local row=rowFrame(nextOrder(),28)
        local idBox=styledBox(row,{Size=UDim2.new(1,-98,0,26),Text="",PlaceholderText="Animation or emote ID"})
        local setButton=create("TextButton",{Size=UDim2.fromOffset(40,26),Position=UDim2.new(1,-94,0,0),BackgroundColor3=Color3.fromRGB(48,105,62),BorderSizePixel=0,
            Text="Set",TextColor3=Color3.new(1,1,1),TextSize=10,Font=Enum.Font.GothamSemibold,Parent=row})
        local revertButton=create("TextButton",{Size=UDim2.fromOffset(50,26),Position=UDim2.new(1,-50,0,0),BackgroundColor3=Color3.fromRGB(117,47,59),BorderSizePixel=0,
            Text="Revert",TextColor3=Color3.new(1,1,1),TextSize=10,Font=Enum.Font.GothamSemibold,Parent=row})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=setButton})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=revertButton})
        local function submitState()
            local value=idBox.Text:match("^%s*(.-)%s*$")
            if value=="" then value=state.emoteStateAnimations[stateName] end
            if setIndividualState(slot,value) then idBox.Text=""
            else statesStatus.Text="Enter a valid animation or emote ID" end
        end
        setButton.Activated:Connect(submitState)
        idBox.FocusLost:Connect(function(enterPressed) if enterPressed then submitState() end end)
        revertButton.Activated:Connect(function()
            idBox.Text=""
            revertIndividualState(slot)
        end)
    end
    speedControl(currentSection)

    -- PRESETS
    currentSection=state.emoteModuleTabs.presets
    do
        local row=rowFrame(nextOrder(),32)
        local stop=create("TextButton",{Size=UDim2.new(0,76,0,26),Position=UDim2.new(0.5,-38,0,2),
            BackgroundColor3=Color3.fromRGB(85,48,62),BorderSizePixel=0,Text="Stop Emote",
            TextColor3=Color3.fromRGB(245,235,240),TextSize=10,Font=Enum.Font.GothamSemibold,Parent=row})
        create("UICorner",{CornerRadius=UDim.new(0,6),Parent=stop})
        stop.MouseButton1Click:Connect(stopEmote)
        speedControl(currentSection,true)
    end
    state.initializeEmoteCollections()
    do
        local list
        local pendingDelete
        local deleteColor=Color3.fromRGB(145,65,79)
        local confirmColor=Color3.fromRGB(218,49,71)
        local function clearDeleteConfirmation()
            if pendingDelete and pendingDelete.button.Parent then pendingDelete.button.BackgroundColor3=deleteColor end
            pendingDelete=nil
        end
        track(state.emoteModuleTabs.presets:GetPropertyChangedSignal("Visible"):Connect(clearDeleteConfirmation))
        local toggle=smallButton(currentSection,"v  Movement State Presets",function(button)
            clearDeleteConfirmation()
            list.Visible=not list.Visible
            button.Text=(list.Visible and "v  " or ">  ").."Movement State Presets"
        end,Color3.fromRGB(54,46,76))
        toggle.TextXAlignment=Enum.TextXAlignment.Left
        create("UIPadding",{PaddingLeft=UDim.new(0,8),Parent=toggle})
        list=create("Frame",{Size=UDim2.new(1,0,0,0),AutomaticSize=Enum.AutomaticSize.Y,
            BackgroundTransparency=1,LayoutOrder=nextOrder(),Parent=currentSection})
        create("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,4),Parent=list})
        refreshStatePresets=function()
            clearDeleteConfirmation()
            for _,child in ipairs(list:GetChildren()) do
                if child:IsA("GuiObject") then child:Destroy() end
            end
            local names={}
            for name,preset in pairs(state.emoteStatePresets) do
                if type(name)=="string" and type(preset)=="table" then table.insert(names,name) end
            end
            table.sort(names,function(a,b)
                local left,right=a:lower(),b:lower()
                if left==right then return a<b end
                return left<right
            end)
            if #names==0 then
                create("TextLabel",{Size=UDim2.new(1,0,0,26),BackgroundTransparency=1,
                    Text="Save a movement preset in States",TextColor3=Color3.fromRGB(165,155,185),
                    TextSize=10,Font=Enum.Font.Gotham,Parent=list})
                return
            end
            for index,name in ipairs(names) do
                local row=create("Frame",{Size=UDim2.new(1,0,0,28),BackgroundTransparency=1,LayoutOrder=index,Parent=list})
                local label=create("TextLabel",{Size=UDim2.new(1,-122,0,26),BackgroundColor3=Color3.fromRGB(44,39,60),
                    BorderSizePixel=0,Text=name,TextColor3=Color3.fromRGB(235,230,245),TextSize=10,Font=Enum.Font.Gotham,
                    TextXAlignment=Enum.TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd,Parent=row})
                create("UICorner",{CornerRadius=UDim.new(0,5),Parent=label})
                create("UIPadding",{PaddingLeft=UDim.new(0,8),PaddingRight=UDim.new(0,6),Parent=label})
                state.addRenameButton(row,label,name,116,function(newName)
                    if state.emoteStatePresets[newName] then return false,"Name already exists" end
                    local preset=state.emoteStatePresets[name]
                    if not preset then return false,"Preset is unavailable" end
                    state.emoteStatePresets[name]=nil; state.emoteStatePresets[newName]=preset
                    local saved=saveGlobalEmoteFavorites()
                    refreshStatePresets()
                    return true,"Renamed to "..newName..(saved and "" or " • session only")
                end)
                local apply=create("TextButton",{Size=UDim2.fromOffset(56,26),Position=UDim2.new(1,-86,0,0),
                    BackgroundColor3=Color3.fromRGB(48,105,62),BorderSizePixel=0,Text="Apply",
                    TextColor3=Color3.new(1,1,1),TextSize=10,Font=Enum.Font.GothamSemibold,Parent=row})
                create("UICorner",{CornerRadius=UDim.new(0,5),Parent=apply})
                apply.Activated:Connect(function()
                    clearDeleteConfirmation()
                    local preset=state.emoteStatePresets[name]
                    if not preset then return end
                    loadStateValues(preset)
                    setPresetAnimationsEnabled(true,true)
                    notifyLucid(name,"State preset selected",Color3.fromRGB(75,210,120))
                end)
                local remove=create("TextButton",{Size=UDim2.fromOffset(26,26),Position=UDim2.new(1,-26,0,0),
                    BackgroundColor3=deleteColor,BorderSizePixel=0,Text="X",TextColor3=Color3.new(1,1,1),
                    TextSize=10,Font=Enum.Font.GothamBold,Parent=row})
                create("UICorner",{CornerRadius=UDim.new(0,5),Parent=remove})
                remove.Activated:Connect(function()
                    local preset=state.emoteStatePresets[name]
                    if not preset then return end
                    if pendingDelete and pendingDelete.button==remove and pendingDelete.preset==preset then
                        state.emoteStatePresets[name]=nil
                        local saved=saveGlobalEmoteFavorites()
                        refreshStatePresets()
                        notifyLucid("State preset deleted",saved and name or (name.." • session only"),Color3.fromRGB(230,105,120))
                        return
                    end
                    clearDeleteConfirmation()
                    local confirmation={button=remove,preset=preset}
                    pendingDelete=confirmation
                    remove.BackgroundColor3=confirmColor
                    task.delay(8,function() if pendingDelete==confirmation then clearDeleteConfirmation() end end)
                end)
            end
        end
        refreshStatePresets()
    end
    smallButton(currentSection,"Advanced / Sync Tools",function() state.emoteModuleTabs.set("Legacy") end,Color3.fromRGB(65,52,95))
    speedControl(state.emoteModuleTabs.favorites,true,state.emoteModuleTabs.favoriteStopRow)
    track(LocalPlayer.CharacterRemoving:Connect(restoreStates))
    track(LocalPlayer.CharacterAdded:Connect(function(character)
        if not state.emotePresetEnabled and not next(individualStates) then return end
        local humanoid=character:WaitForChild("Humanoid",5)
        if humanoid then humanoid:WaitForChild("Animator",5) end
        character:WaitForChild("Animate",5)
        if screenGui.Parent and character==LocalPlayer.Character and (state.emotePresetEnabled or next(individualStates)) then applyStates() end
    end))
    addCleanup(function() restoreStates(); state.emoteStatesApi=nil end)
end
state.initializeEmoteStudio({play=playEmote,getTrack=function() return emoteTrack end})

-- Advanced emote tools live in their own closure so Potassium does not add
-- their locals to initializeV4Toolkit's register frame.
currentSection=state.emoteModuleTabs.new
local legacyBack=create("TextButton",{Size=UDim2.new(1,0,0,28),BackgroundColor3=Color3.fromRGB(65,52,95),BorderSizePixel=0,
    Text="< Back to Presets",TextColor3=Color3.fromRGB(235,225,250),TextSize=11,Font=Enum.Font.GothamSemibold,
    LayoutOrder=nextOrder(),Parent=currentSection})
create("UICorner",{CornerRadius=UDim.new(0,6),Parent=legacyBack})
legacyBack.MouseButton1Click:Connect(function() state.emoteModuleTabs.set("Presets") end)
state.initializeAdvancedEmotes=function(api)
    local paused=false
    local loopConnection=nil
    local playlistGeneration=0
    local poseHeld=false
    local posePercent=0
    state.emoteCategoryFilter=state.emoteCategoryFilter or "All"
    state.emoteSortMode="Name"
    state.emoteFavoriteQuery=state.emoteFavoriteQuery or ""
    state.emoteHotkeyName=state.emoteHotkeyName or "H"

    sectionLabel("Playback Controls",nextOrder())
    local advancedStopButton=actionButton("Stop Emote",function() api.stop() end,Color3.fromRGB(85,48,62))
    actionButton("Pause / Resume Emote",function(button)
        local track=api.getTrack()
        if not track then button.Text="No emote playing"; return end
        paused=not paused
        state.emotePlaybackPaused=paused
        if paused then track:AdjustSpeed(0); button.Text="Resume Emote"
        else track:AdjustSpeed(api.getSpeed()); button.Text="Pause Emote" end
    end)
    actionButton("Restart Current Emote",function(button)
        local track=api.getTrack()
        if track then track.TimePosition=0; track:AdjustSpeed(api.getSpeed()); paused=false; state.emotePlaybackPaused=false; button.Text="Emote restarted"
        else button.Text="No emote playing" end
    end)
    actionButton("Repeat Last Emote",function(button)
        local last=state.emoteLast
        if last then api.play(last.id,last.name); button.Text="Repeating "..last.name else button.Text="No recent emote" end
    end)
    local loopButton=actionButton("Loop Mode: "..state.emoteLoopMode,function(button)
        local current=state.emoteLoopMode
        state.emoteLoopMode=current=="Infinite" and "Once" or (current=="Once" and "Counted" or "Infinite")
        button.Text="Loop Mode: "..state.emoteLoopMode
        local track=api.getTrack(); if track then track.Looped=state.emoteLoopMode~="Once" end
    end)
    local loopCountRow=rowFrame(nextOrder(),28)
    local loopCountBox=styledBox(loopCountRow,{Size=UDim2.new(1,0,0,24),Text=tostring(state.emoteLoopCount),PlaceholderText="Counted loop plays (2-100)"})
    loopCountBox.FocusLost:Connect(function()
        state.emoteLoopCount=math.clamp(math.floor(tonumber(loopCountBox.Text) or 3),2,100); loopCountBox.Text=tostring(state.emoteLoopCount)
    end)
    actionButton("Save Speed for Current Emote",function(button)
        local current=state.emoteCurrent
        if not current then button.Text="No emote playing"; return end
        state.emoteSpeeds[tostring(current.id)]=api.getSpeed(); saveGlobalEmoteFavorites()
        button.Text="Saved "..string.format("%.1fx",api.getSpeed()).." for "..current.name
    end)

    sectionLabel("Pose Hold / Timeline",nextOrder())
    local poseRow=rowFrame(nextOrder(),28)
    local poseBox=styledBox(poseRow,{Size=UDim2.new(1,0,0,24),Text="0",PlaceholderText="Timeline percent (0-100)"})
    local function applyPose()
        local track=api.getTrack(); if not track or track.Length<=0 then return end
        posePercent=math.clamp(tonumber(poseBox.Text) or posePercent,0,100); poseBox.Text=tostring(math.floor(posePercent+0.5))
        track.TimePosition=track.Length*(posePercent/100)
        if poseHeld then track:AdjustSpeed(0) end
    end
    poseBox.FocusLost:Connect(applyPose)
    createToggle("Pose Hold",nextOrder(),false,function(on)
        poseHeld=on; state.emotePoseHeld=on; local track=api.getTrack()
        if track then if on then applyPose(); track:AdjustSpeed(0) else track:AdjustSpeed(api.getSpeed()) end end
    end)
    actionButton("Timeline -5%",function() posePercent=math.max(0,posePercent-5); poseBox.Text=tostring(posePercent); applyPose() end)
    actionButton("Timeline +5%",function() posePercent=math.min(100,posePercent+5); poseBox.Text=tostring(posePercent); applyPose() end)

    sectionLabel("History, Aliases & Favorites",nextOrder())
    local aliasRow=rowFrame(nextOrder(),28)
    local aliasBox=styledBox(aliasRow,{Size=UDim2.new(1,0,0,24),Text="",PlaceholderText="Alias for current emote"})
    actionButton("Save Alias for Current Emote",function(button)
        local current=state.emoteCurrent; local alias=aliasBox.Text:match("^%s*(.-)%s*$")
        if not current or alias=="" then button.Text="Play an emote and enter an alias"; return end
        state.emoteAliases[tostring(current.id)]=alias; saveGlobalEmoteFavorites(); button.Text="Alias saved: "..alias
    end)
    local favoriteSearchRow=rowFrame(nextOrder(),28)
    local favoriteSearchBox=styledBox(favoriteSearchRow,{Size=UDim2.new(1,0,0,24),Text=state.emoteFavoriteQuery,PlaceholderText="Search favorites/aliases"})
    favoriteSearchBox.FocusLost:Connect(function(enter)
        state.emoteFavoriteQuery=favoriteSearchBox.Text:match("^%s*(.-)%s*$"); if enter then api.showFavorites() end
    end)
    local sortButton=actionButton("Favorite Sort: Alphabetical",function(button)
        state.emoteSortMode="Name"; button.Text="Favorite Sort: Alphabetical"; api.showFavorites()
    end)
    actionButton("Show Emote History",function()
        api.showItems(state.emoteHistory,"History is empty")
    end)
    actionButton("Clear Emote History",function(button)
        table.clear(state.emoteHistory); saveGlobalEmoteFavorites(); button.Text="History cleared"
    end,Color3.fromRGB(85,48,62))
    local categoryButton=actionButton("Catalog Filter: "..state.emoteCategoryFilter,function(button)
        local nextCategory={All="Dance",Dance="Pose",Pose="Idle",Idle="Movement",Movement="All"}
        state.emoteCategoryFilter=nextCategory[state.emoteCategoryFilter] or "All"; button.Text="Catalog Filter: "..state.emoteCategoryFilter
    end)
    local resultLimitRow=rowFrame(nextOrder(),28)
    local resultLimitBox=styledBox(resultLimitRow,{Size=UDim2.new(1,0,0,24),Text=tostring(state.emoteResultLimit),PlaceholderText="Catalog results (10-30)"})
    resultLimitBox.FocusLost:Connect(function()
        state.emoteResultLimit=math.clamp(math.floor(tonumber(resultLimitBox.Text) or 30),10,30); resultLimitBox.Text=tostring(state.emoteResultLimit)
    end)
    actionButton("Cancel Catalog Search",function(button) api.cancelSearch(); button.Text="Search cancelled" end,Color3.fromRGB(85,48,62))

    sectionLabel("Playlists",nextOrder())
    local playlistRow=rowFrame(nextOrder(),28)
    local playlistBox=styledBox(playlistRow,{Size=UDim2.new(1,0,0,24),Text="default",PlaceholderText="Playlist name"})
    actionButton("Add Current Emote to Playlist",function(button)
        local current=state.emoteCurrent; local name=playlistBox.Text:match("^%s*(.-)%s*$")
        if not current or name=="" then button.Text="Play an emote and name the playlist"; return end
        state.emotePlaylists[name]=state.emotePlaylists[name] or {}
        table.insert(state.emotePlaylists[name],{id=current.id,name=current.name}); saveGlobalEmoteFavorites(); button.Text="Added to "..name
    end)
    actionButton("Remove Current Emote from Playlist",function(button)
        local current=state.emoteCurrent; local name=playlistBox.Text:match("^%s*(.-)%s*$"); local list=state.emotePlaylists[name]
        if not current or type(list)~="table" then button.Text="Current emote/playlist unavailable"; return end
        local removed=0
        for index=#list,1,-1 do if tostring(list[index].id)==tostring(current.id) then table.remove(list,index); removed=removed+1 end end
        saveGlobalEmoteFavorites(); button.Text=removed>0 and ("Removed from "..name) or "Emote not in playlist"
    end)
    actionButton("Show Selected Playlist",function(button)
        local list=state.emotePlaylists[playlistBox.Text:match("^%s*(.-)%s*$")]
        if list then api.showItems(list,"Playlist is empty") else button.Text="Playlist not found" end
    end)
    local function playPlaylist(randomize)
        local list=state.emotePlaylists[playlistBox.Text:match("^%s*(.-)%s*$")]
        if type(list)~="table" or #list==0 then return false end
        playlistGeneration=playlistGeneration+1; local generation=playlistGeneration
        task.spawn(function()
            local index=1
            while generation==playlistGeneration and screenGui.Parent do
                local item=randomize and list[math.random(1,#list)] or list[index]
                api.play(item.id,item.name); task.wait(math.max(1,tonumber(state.emoteAutoInterval) or 8))
                index=index%#list+1
            end
        end)
        return true
    end
    actionButton("Play Selected Playlist",function(button) if not playPlaylist(false) then button.Text="Playlist not found/empty" end end)
    actionButton("List Playlist Names",function(button)
        local names={}; for name in pairs(state.emotePlaylists) do table.insert(names,name) end; table.sort(names)
        button.Text=#names>0 and table.concat(names," | ") or "No playlists"
    end)
    actionButton("Delete Selected Playlist",function(button)
        local name=playlistBox.Text:match("^%s*(.-)%s*$")
        if state.emotePlaylists[name] then state.emotePlaylists[name]=nil; saveGlobalEmoteFavorites(); button.Text="Deleted "..name else button.Text="Playlist not found" end
    end,Color3.fromRGB(85,48,62))
    actionButton("Stop Playlist / Automation",function(button) playlistGeneration=playlistGeneration+1; state.emoteAutoMode="Off"; button.Text="Automation stopped" end,Color3.fromRGB(85,48,62))

    sectionLabel("Automation",nextOrder())
    local intervalRow=rowFrame(nextOrder(),28)
    local intervalBox=styledBox(intervalRow,{Size=UDim2.new(1,0,0,24),Text=tostring(state.emoteAutoInterval),PlaceholderText="Seconds between emotes"})
    intervalBox.FocusLost:Connect(function() state.emoteAutoInterval=math.clamp(tonumber(intervalBox.Text) or 8,1,300); intervalBox.Text=tostring(state.emoteAutoInterval) end)
    actionButton("Random Favorite Automation",function(button)
        local favorites={}; for _,item in pairs(state.emoteFavorites) do table.insert(favorites,item) end
        if #favorites==0 then button.Text="No favorites"; return end
        playlistGeneration=playlistGeneration+1; local generation=playlistGeneration; state.emoteAutoMode="Random Favorites"
        task.spawn(function()
            while generation==playlistGeneration and screenGui.Parent do
                local item=favorites[math.random(1,#favorites)]; api.play(item.id,item.name)
                task.wait(math.max(1,tonumber(state.emoteAutoInterval) or 8))
            end
        end)
    end)
    createToggle("Resume Last Emote After Respawn",nextOrder(),state.emoteResumeRespawn,function(on) state.emoteResumeRespawn=on end)
    createToggle("Auto-play Last Emote On Join",nextOrder(),state.emoteAutoPlayJoin,function(on) state.emoteAutoPlayJoin=on end)
    createToggle("Stop Emote When Jumping",nextOrder(),state.emoteStopOnJump,function(on) state.emoteStopOnJump=on end)
    createToggle("Stop Emote When Sitting",nextOrder(),state.emoteStopOnSit,function(on) state.emoteStopOnSit=on end)
    createToggle("Stop Emote When Equipping Tool",nextOrder(),state.emoteStopOnTool,function(on) state.emoteStopOnTool=on end)
    local hotkeyRow=rowFrame(nextOrder(),28)
    local hotkeyBox=styledBox(hotkeyRow,{Size=UDim2.new(1,0,0,24),Text=state.emoteHotkeyName,PlaceholderText="Repeat-last key (example: H)"})
    hotkeyBox.FocusLost:Connect(function()
        local name=hotkeyBox.Text:match("^%s*(.-)%s*$"); if Enum.KeyCode[name] then state.emoteHotkeyName=name else hotkeyBox.Text=state.emoteHotkeyName end
    end)
    actionButton("Clear Repeat-Emote Hotkey",function(button)
        state.emoteHotkeyName="Unbound"; hotkeyBox.Text="Unbound"; button.Text="Emote hotkey cleared"
    end,Color3.fromRGB(85,48,62))

    sectionLabel("Advanced Sync",nextOrder())
    local syncModeButton=actionButton("Sync Mode: "..state.emoteSyncMode,function(button)
        local nextMode={Animation="Speed",Speed="Precise",Precise="Smooth",Smooth="Animation"}
        state.emoteSyncMode=nextMode[state.emoteSyncMode] or "Precise"; button.Text="Sync Mode: "..state.emoteSyncMode
    end)
    local delayRow=rowFrame(nextOrder(),28)
    local delayBox=styledBox(delayRow,{Size=UDim2.new(1,0,0,24),Text=tostring(state.emoteSyncDelay),PlaceholderText="Sync delay, seconds (-2 to 2)"})
    delayBox.FocusLost:Connect(function() state.emoteSyncDelay=math.clamp(tonumber(delayBox.Text) or 0,-2,2); delayBox.Text=string.format("%.2f",state.emoteSyncDelay) end)
    actionButton("Use Most Recent Sync Player",function(button)
        local name=state.emoteRecentSyncPlayers[1]
        if name then api.setSyncName(name); api.beginSync(); button.Text="Syncing "..name else button.Text="No recent sync player" end
    end)

    sectionLabel("Backup / Transfer",nextOrder())
    local transferRow=rowFrame(nextOrder(),52)
    local transferBox=styledBox(transferRow,{Size=UDim2.new(1,0,0,48),Text="",PlaceholderText="Favorites JSON for import/export",MultiLine=true,TextWrapped=true})
    actionButton("Export Emote Library",function(button)
        local ok,text=pcall(function() return HttpService:JSONEncode({favorites=state.emoteFavorites,aliases=state.emoteAliases,playlists=state.emotePlaylists,speeds=state.emoteSpeeds,collections=state.emoteCollections,customs=state.emoteCustoms}) end)
        if ok then transferBox.Text=text; if setclipboard then setclipboard(text) end; button.Text="Library exported" else button.Text="Export failed" end
    end)
    actionButton("Import Emote Library",function(button)
        local ok,data=pcall(function() return HttpService:JSONDecode(transferBox.Text) end)
        if not ok or type(data)~="table" then button.Text="Invalid JSON"; return end
        if type(data.favorites)=="table" then mergeEmoteFavoriteRecords(state.emoteFavorites,data.favorites) end
        if type(data.aliases)=="table" then for id,value in pairs(data.aliases) do state.emoteAliases[id]=value end end
        if type(data.playlists)=="table" then for name,list in pairs(data.playlists) do state.emotePlaylists[name]=list end end
        if type(data.speeds)=="table" then for id,value in pairs(data.speeds) do state.emoteSpeeds[id]=value end end
        if type(data.customs)=="table" then for key,item in pairs(data.customs) do if type(item)=="table" then state.emoteCustoms[key]=item end end end
        if type(data.collections)=="table" then for name,list in pairs(data.collections) do state.emoteCollections[name]=list end end
        if state.emoteCollectionApi then state.emoteCollectionApi.refresh() end
        state.refreshAssetEmoteFavoriteViews()
        saveGlobalEmoteFavorites(); button.Text="Library imported"
    end)

    state.emoteAdvancedOnPlayed=function(item,track)
        item.lastUsed=os.time()
        local favorite=state.emoteFavorites[emoteFavoriteKey(item.id)]; if favorite then favorite.lastUsed=item.lastUsed end
        for index=#state.emoteHistory,1,-1 do if tostring(state.emoteHistory[index].id)==tostring(item.id) then table.remove(state.emoteHistory,index) end end
        table.insert(state.emoteHistory,1,{id=item.id,name=item.name,lastUsed=item.lastUsed})
        while #state.emoteHistory>20 do table.remove(state.emoteHistory) end
        if loopConnection then loopConnection:Disconnect(); loopConnection=nil end
        if state.emoteLoopMode=="Counted" then
            local loops=0; track.Looped=true
            loopConnection=track.DidLoop:Connect(function()
                loops=loops+1
                if loops>=math.max(1,(tonumber(state.emoteLoopCount) or 3)-1) then track.Looped=false; loopConnection:Disconnect(); loopConnection=nil end
            end)
        end
        saveGlobalEmoteFavorites()
    end
    state.emoteAdvancedRefresh=function()
        loopButton.Text="Loop Mode: "..tostring(state.emoteLoopMode)
        sortButton.Text="Favorite Sort: Alphabetical"
        categoryButton.Text="Catalog Filter: "..tostring(state.emoteCategoryFilter)
        syncModeButton.Text="Sync Mode: "..tostring(state.emoteSyncMode)
        intervalBox.Text=tostring(state.emoteAutoInterval); resultLimitBox.Text=tostring(state.emoteResultLimit)
        loopCountBox.Text=tostring(state.emoteLoopCount)
        delayBox.Text=string.format("%.2f",tonumber(state.emoteSyncDelay) or 0); hotkeyBox.Text=tostring(state.emoteHotkeyName)
    end
    track(UserInputService.InputBegan:Connect(function(input,processed)
        if state.emoteHotkeyName~="Unbound" and not processed and UserInputService:GetFocusedTextBox()==nil
            and input.KeyCode==Enum.KeyCode[state.emoteHotkeyName] then
            local last=state.emoteLast; if last then api.play(last.id,last.name) end
        end
    end))
    local function bindJumpStop(character)
        local humanoid=character and character:FindFirstChildOfClass("Humanoid")
        if humanoid then track(humanoid.StateChanged:Connect(function(_,newState)
            if state.emoteStopOnJump and (newState==Enum.HumanoidStateType.Jumping or newState==Enum.HumanoidStateType.Freefall) then api.stop() end
            if state.emoteStopOnSit and newState==Enum.HumanoidStateType.Seated then api.stop() end
        end)) end
        if character then track(character.ChildAdded:Connect(function(child)
            if state.emoteStopOnTool and child:IsA("Tool") then api.stop() end
        end)) end
    end
    if LocalPlayer.Character then bindJumpStop(LocalPlayer.Character) end
    track(LocalPlayer.CharacterAdded:Connect(function(character) task.defer(bindJumpStop,character) end))
    addCleanup(function() playlistGeneration=playlistGeneration+1; if loopConnection then loopConnection:Disconnect() end end)
    if state.emoteAutoPlayJoin and state.emoteLast then
        task.delay(1,function() if screenGui.Parent and state.emoteLast then api.play(state.emoteLast.id,state.emoteLast.name) end end)
    end
end
state.emoteCommandApi={
    play=playEmote,stop=stopEmote,getTrack=function() return emoteTrack end,getSpeed=function() return emoteSpeed end,
    showFavorites=showFavoriteEmotes,showItems=function(items,emptyText)
        emoteView="advanced"; emoteResults.Parent=state.emoteModuleTabs.new; clearEmoteResults()
        for _,item in ipairs(items or {}) do if item.id then createEmoteResult(item.id,item.name or ("Emote "..item.id)) end end
        emoteStatus.Text=#(items or {})>0 and ("Showing "..#items.." emotes") or emptyText
    end,
    setSyncName=function(name) emoteSyncBox.Text=name end,beginSync=beginEmoteSync,
    stopSync=function() stopEmoteSync(true) end,
    cancelSearch=function()
        emoteRequestGeneration=emoteRequestGeneration+1; emoteLoading=false; emoteSearchButton.Text="Search"; emoteStatus.Text="Catalog search cancelled"
    end,
}
state.initializeAdvancedEmotes(state.emoteCommandApi)
currentSection=state.emoteModuleTabs.root
do
    local emotesDock=categoryMeta.Emotes.dock
    local detachedScroll=emotesDock:FindFirstChildWhichIsA("ScrollingFrame")
    local resizeQueued=false
    state.updateEmoteResultsHeight=function()
        if resizeQueued then return end
        resizeQueued=true
        task.defer(function()
            resizeQueued=false
            local parent=emoteResults.Parent
            if not screenGui.Parent or not parent or not parent.Visible then return end
            local layout=parent:FindFirstChildWhichIsA("UIListLayout")
            if not layout then return end
            local scroll=emoteResults:IsDescendantOf(emotesDock) and detachedScroll or content
            local scale=panelLayoutScale(emoteResults)
            local viewport=math.floor(scroll.AbsoluteWindowSize.Y/scale+0.5)
            if viewport<emoteRowHeight then return end
            local stride=emoteRowHeight+emoteRowGap
            local controls=math.max(0,math.round((layout.AbsoluteContentSize.Y-emoteResults.AbsoluteSize.Y)/scale))
            -- On short panels, the outer scrollbar can move the controls
            -- out of the way while leaving room for several full results.
            local minimum=math.min(viewport,3*stride-emoteRowGap)
            local available=math.max(minimum,viewport-controls)
            local rows=math.max(1,math.floor((available+emoteRowGap)/stride))
            local filledRows=0
            for _,child in ipairs(emoteResults:GetChildren()) do
                if child:IsA("GuiObject") and child.Visible then filledRows+=1 end
            end
            if filledRows>0 then rows=math.min(rows,filledRows) end
            local size=UDim2.new(1,0,0,rows*stride-emoteRowGap)
            local canvas=UDim2.fromOffset(0,math.max(0,filledRows*stride-emoteRowGap))
            if emoteResults.Size~=size then emoteResults.Size=size end
            if emoteResults.CanvasSize~=canvas then emoteResults.CanvasSize=canvas end
        end)
    end
    for _,scroll in ipairs({content,detachedScroll}) do
        track(scroll:GetPropertyChangedSignal("AbsoluteWindowSize"):Connect(state.updateEmoteResultsHeight))
    end
    for _,tab in ipairs({"main","favorites","player","legacy"}) do
        local layout=state.emoteModuleTabs[tab]:FindFirstChildWhichIsA("UIListLayout")
        track(layout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(state.updateEmoteResultsHeight))
    end
    track(emoteResultLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(state.updateEmoteResultsHeight))
    track(emoteResults:GetPropertyChangedSignal("Parent"):Connect(state.updateEmoteResultsHeight))
    track(emotesDock:GetPropertyChangedSignal("Visible"):Connect(state.updateEmoteResultsHeight))
    state.updateEmoteResultsHeight()
end
track(LocalPlayer.CharacterAdded:Connect(function()
    local syncTarget=emoteSyncActive and emoteSyncPlayer or nil
    local resumeItem=state.emoteResumeRespawn and state.emoteLast or nil
    if currentEmoteName or emoteTrack then stopEmote() end
    if syncTarget and syncTarget.Parent==Players then
        emoteSyncPlayer=syncTarget; emoteSyncActive=true; emoteSyncElapsed=1
        emoteStatus.Text="Resuming sync with "..syncTarget.Name.."..."
    elseif resumeItem then
        task.delay(1,function()
            if screenGui.Parent and LocalPlayer.Character and state.emoteResumeRespawn then playEmote(resumeItem.id,resumeItem.name) end
        end)
    end
end))
addCleanup(stopEmote)

-- Server utilities.
useCategory("Servers")
sectionLabel("Server Utilities", nextOrder())
local jobRow = rowFrame(nextOrder())
local jobIdBox = styledBox(jobRow, { Size=UDim2.new(1,0,0,26), Text="", PlaceholderText="Paste Job ID..." })
local function currentServerJoinLink()
    local placeId=tostring(game.PlaceId or "")
    local jobId=tostring(game.JobId or "")
    if placeId=="" or placeId=="0" or jobId=="" then return nil end
    return "https://www.roblox.com/games/start?placeId="..placeId.."&gameInstanceId="..jobId
end
local function currentMobileServerJoinLink()
    local placeId=tostring(game.PlaceId or "")
    local jobId=tostring(game.JobId or "")
    if placeId=="" or placeId=="0" or jobId=="" then return nil end
    return "roblox://experiences/start?placeId="..placeId.."&gameInstanceId="..jobId
end
actionButton("Copy Job ID", function(button)
    if setclipboard then setclipboard(game.JobId); button.Text="Copied Job ID" else button.Text=game.JobId end
end)
actionButton("Join Job ID", function(button)
    local id = jobIdBox.Text:match("^%s*(.-)%s*$")
    if id == "" then button.Text="Paste a Job ID above"; return end
    TeleportService:TeleportToPlaceInstance(game.PlaceId, id, LocalPlayer)
end)
actionButton("Server Hop", function(button)
    button.Text = "Finding server..."
    task.spawn(function()
        local ok, data = pcall(function()
            return HttpService:JSONDecode(game:HttpGet("https://games.roblox.com/v1/games/"..game.PlaceId.."/servers/Public?sortOrder=Asc&limit=100"))
        end)
        if ok and data and data.data then
            for _, server in ipairs(data.data) do
                if server.id ~= game.JobId and server.playing < server.maxPlayers then
                    TeleportService:TeleportToPlaceInstance(game.PlaceId, server.id, LocalPlayer); return
                end
            end
        end
        button.Text="No server found"; task.delay(1.5,function() if button.Parent then button.Text="Server Hop" end end)
    end)
end)

-- Profiles save only portable settings; character positions are deliberately excluded.
do
useCategory("Interface")
sectionLabel("Profile & Safety", nextOrder())
local compactMode=false
createToggle("Compact Panel",nextOrder(),false,function(on)
    compactMode=on
    if not minimized then mainFrame.Size=on and UDim2.new(0,310,0,410) or UDim2.new(0,310,0,520) end
    searchRow.Visible=not on
    if statusLabelRef then statusLabelRef.Visible=not on end
end)
create("TextLabel",{Size=UDim2.new(1,0,0,32),BackgroundTransparency=1,
    Text="Safety: intrusive toggles never auto-enable when a profile loads.",AutomaticSize=Enum.AutomaticSize.Y,
    TextWrapped=true,TextColor3=Color3.fromRGB(145,180,155),TextSize=10,Font=Enum.Font.Gotham,
    LayoutOrder=nextOrder(),Parent=currentSection})
local profileNameRow=rowFrame(nextOrder(),28)
local profileNameBox=styledBox(profileNameRow,{Size=UDim2.new(1,0,0,26),Text="default",PlaceholderText="Profile name"})
local activeProfileName=nil
local profileListOpen=false
local profileListButton=create("TextButton",{Size=UDim2.new(1,0,0,26),BackgroundColor3=Color3.fromRGB(54,46,76),
    BorderSizePixel=0,Text=">  Saved Profiles",TextColor3=Color3.fromRGB(225,215,240),TextSize=11,
    Font=Enum.Font.GothamSemibold,LayoutOrder=nextOrder(),Parent=currentSection})
create("UICorner",{CornerRadius=UDim.new(0,6),Parent=profileListButton})
local profileList=create("Frame",{Size=UDim2.new(1,0,0,0),AutomaticSize=Enum.AutomaticSize.Y,
    BackgroundTransparency=1,Visible=false,LayoutOrder=nextOrder(),Parent=currentSection})
create("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,4),Parent=profileList})
local loadNamedProfile
local requestProfileDeletion
local renameProfile
local profileDeleteColor=Color3.fromRGB(157,75,86)
local function refreshProfileList()
    for _,child in ipairs(profileList:GetChildren()) do if child:IsA("GuiObject") then child:Destroy() end end
    local names={}
    if listfiles then
        local ok,files=pcall(listfiles,"LucidPanel")
        if ok and type(files)=="table" then
            for _,path in ipairs(files) do
                local normalized=tostring(path):gsub("\\","/")
                local name=normalized:match("/profile_([%w_ %-]+)%.json$") or normalized:match("^profile_([%w_ %-]+)%.json$")
                if name and not name:match("_backup$") then table.insert(names,name) end
            end
        end
    end
    table.sort(names,function(a,b) return a:lower()<b:lower() end)
    if #names==0 then
        create("TextLabel",{Size=UDim2.new(1,0,0,24),BackgroundTransparency=1,
            Text=listfiles and "No saved profiles found" or "Executor cannot list files",
            TextColor3=Color3.fromRGB(145,135,160),TextSize=10,Font=Enum.Font.Gotham,Parent=profileList})
    else
        for index,name in ipairs(names) do
            local row=create("Frame",{Size=UDim2.new(1,0,0,26),BackgroundTransparency=1,
                LayoutOrder=index,Parent=profileList})
            local entry=create("TextButton",{Size=UDim2.new(1,-64,1,0),BackgroundColor3=Color3.fromRGB(44,39,60),
                BorderSizePixel=0,Text=name,TextTruncate=Enum.TextTruncate.AtEnd,TextColor3=Color3.fromRGB(225,220,235),
                TextSize=11,Font=Enum.Font.Gotham,Parent=row})
            create("UICorner",{CornerRadius=UDim.new(0,5),Parent=entry})
            state.addRenameButton(row,entry,name,58,function(newName) return renameProfile(name,newName) end)
            entry.MouseButton1Click:Connect(function()
                profileNameBox.Text=name; profileListOpen=false; profileList.Visible=false
                profileListButton.Text=">  Saved Profiles: "..name
                if loadNamedProfile then task.defer(function() loadNamedProfile(entry) end) end
            end)
            local remove=create("TextButton",{Name="DeleteProfile",Size=UDim2.fromOffset(28,26),Position=UDim2.new(1,-28,0,0),
                BorderSizePixel=0,BackgroundColor3=profileDeleteColor,Text="X",TextColor3=Color3.fromRGB(255,225,230),
                TextSize=12,Font=Enum.Font.GothamBold,Parent=row})
            create("UICorner",{CornerRadius=UDim.new(0,5),Parent=remove})
            remove.Activated:Connect(function() requestProfileDeletion(name,remove) end)
        end
    end
end
profileListButton.MouseButton1Click:Connect(function()
    profileListOpen=not profileListOpen; profileList.Visible=profileListOpen
    profileListButton.Text=(profileListOpen and "v  " or ">  ").."Saved Profiles"
    if profileListOpen then refreshProfileList() end
end)
local function getProfilePath(profileOverride)
    local safeName=tostring(profileOverride or profileNameBox.Text):gsub("[^%w_ %-]",""):match("^ *(.-) *$")
    if safeName=="" then safeName="default" end
    if not profileOverride then profileNameBox.Text=safeName end
    return "LucidPanel/profile_"..safeName..".json",safeName
end
local function saveNamedProfile(button,profileOverride,silent,highlightsOnly)
    if not writefile then
        if button then button.Text="File API unavailable" end
        return false
    end
    pcall(function() if makefolder and (not isfolder or not isfolder("LucidPanel")) then makefolder("LucidPanel") end end)
    -- Preserve waypoint groups belonging to other places when this profile is
    -- updated. PlaceId isolation prevents coordinates leaking across games.
    local payload = {}
    local profilePath,savedName=getProfilePath(profileOverride)
    if highlightsOnly then
        -- Never replace movement, toggles, windows or numeric settings while
        -- automatically persisting a highlight mutation.
        if not readfile then return false,savedName end
        local decodedOk,existing=pcall(function() return HttpService:JSONDecode(readfile(profilePath)) end)
        if not decodedOk or type(existing)~="table" then return false,savedName end
        existing.yellowHighlights=state.yellowHighlightApi.getNames()
        existing.pinkHighlights=state.pinkHighlightApi.getNames()
        existing.blackHighlights=state.blackHighlightApi.getNames()
        existing.exploiterHighlights=state.orangeHighlightApi.getNames()
        existing.highlightsSavedAt=os.time()
        local encodedOk,encoded=pcall(function() return HttpService:JSONEncode(existing) end)
        if not encodedOk then return false,savedName end
        local ok=pcall(writefile,profilePath,encoded)
        return ok,savedName
    end
    if readfile and (not isfile or isfile(profilePath)) then
        pcall(function() payload=HttpService:JSONDecode(readfile(profilePath)) end)
    end
    if type(payload)~="table" then payload={} end
    payload.version=6
    payload.savedAt=os.time()
    payload.values={}
    for key,value in pairs(state) do
        if type(value)=="number" or type(value)=="string" then payload.values[key]=value end
    end
    payload.toggles={}
    payload.favorites={}
    for name in pairs(state.favoriteNames or {}) do payload.favorites[name]=true end
    payload.yellowHighlights=state.yellowHighlightApi.getNames and state.yellowHighlightApi.getNames() or {}
    payload.pinkHighlights=state.pinkHighlightApi.getNames and state.pinkHighlightApi.getNames() or {}
    payload.blackHighlights=state.blackHighlightApi.getNames and state.blackHighlightApi.getNames() or {}
    payload.exploiterHighlights=state.orangeHighlightApi.getNames and state.orangeHighlightApi.getNames() or {}
    payload.hiddenNamedPlayers=state.namedPlayerHiderApi and state.namedPlayerHiderApi.getNames and state.namedPlayerHiderApi.getNames() or {}
    payload.hitboxExclusions=state.hitboxApi and state.hitboxApi.getExcludedEntries() or {}
    -- Emote favorites are global and saved independently of named profiles.
    payload.keybinds={}
    for name,key in pairs(shortcutKeys or {}) do payload.keybinds[name]=key and key.Name or "Unbound" end
    for _,name in ipairs({"Fly","Noclip","Freecam","Migraine","Photo Mode","Character Recovery","Loop Go To","Bat Macro"}) do
        if not shortcutKeys[name] then payload.keybinds[name]="Unbound" end
    end
    payload.interface={opacity=1-mainFrame.BackgroundTransparency,
        xScale=mainFrame.Position.X.Scale,xOffset=mainFrame.Position.X.Offset,
        yScale=mainFrame.Position.Y.Scale,yOffset=mainFrame.Position.Y.Offset,
        width=mainExpandedSize.X.Offset,height=mainExpandedSize.Y.Offset,minimized=minimized,
        dockXScale=state.lucidDock and state.lucidDock.Position.X.Scale or 0.5,
        dockXOffset=state.lucidDock and state.lucidDock.Position.X.Offset or 0,
        dockYScale=state.lucidDock and state.lucidDock.Position.Y.Scale or 1,
        dockYOffset=state.lucidDock and state.lucidDock.Position.Y.Offset or -10}
    payload.lighting={playerLightEnabled=state.playerLightEnabled==true,
        brightness=Lighting.Brightness,exposure=state.getUnclampedExposure and state.getUnclampedExposure() or Lighting.ExposureCompensation,
        clockTime=Lighting.ClockTime,fogStart=Lighting.FogStart,fogEnd=Lighting.FogEnd,
        ambient={Lighting.Ambient.R,Lighting.Ambient.G,Lighting.Ambient.B},
        outdoorAmbient={Lighting.OutdoorAmbient.R,Lighting.OutdoorAmbient.G,Lighting.OutdoorAmbient.B}}
    payload.windows={}
    for _,detachable in ipairs(detachableWindows) do
        local window=detachable.window
        payload.windows[window.Name]={xScale=window.Position.X.Scale,xOffset=window.Position.X.Offset,
            yScale=window.Position.Y.Scale,yOffset=window.Position.Y.Offset,
            width=window.Size.X.Offset,height=window.Size.Y.Offset>36 and window.Size.Y.Offset or detachable.expandedHeight,
            pinned=detachable.isPinned(),detached=detachable.isDetached(),
            minimized=detachable.isMinimized and detachable.isMinimized()}
    end
    payload.categories={}
    for name,meta in pairs(categoryMeta) do
        if meta.isOpen then payload.categories[name]=meta.isOpen() end
    end
    payload.waypointsByPlace=payload.waypointsByPlace or {}
    local savedWaypoints={}
    for name, point in pairs(waypoints) do
        savedWaypoints[name]={point:GetComponents()}
    end
    payload.waypointsByPlace[tostring(game.PlaceId)]=savedWaypoints
    for name, enabled in pairs(activeFeatures) do payload.toggles[name]=enabled end
    -- Target selection belongs to this session; never auto-extend an unrelated
    -- player when a profile loads in another server.
    payload.toggles["Extend Selected Player Limb"]=nil
    payload.toggles["Extend All Players"]=nil
    payload.toggles["Bat Click + Re-equip"]=nil -- Never start attacks from a saved profile.
    payload.toggles["Hold Mouse 1"]=nil
    payload.toggles["Hold Mouse 2"]=nil
    local encodedOk, encoded = pcall(function() return HttpService:JSONEncode(payload) end)
    if encodedOk and readfile and (not isfile or isfile(profilePath)) then
        local backupPath=profilePath:gsub("%.json$","_backup.json")
        pcall(function()
            local existing=readfile(profilePath)
            local decoded=HttpService:JSONDecode(existing)
            if type(decoded)=="table" then writefile(backupPath,existing) end
        end)
    end
    local ok = encodedOk and pcall(writefile, profilePath, encoded)
    local resultText=ok and "Profile saved" or (encodedOk and "Write failed" or "Profile data invalid")
    if button then button.Text=resultText end
    if not silent then notifyLucid(ok and "Profile saved" or "Profile save failed",
        ok and savedName or resultText,ok and Color3.fromRGB(75,210,120) or Color3.fromRGB(230,90,105)) end
    if ok and profileListOpen then refreshProfileList() end
    if button then task.delay(1.5,function() if button.Parent then button.Text="Save Named Profile" end end) end
    return ok,savedName
end
local saveProfileButton=actionButton("Save Named Profile", function(button)
    local ok,savedName=saveNamedProfile(button,nil,false)
    if ok then activeProfileName=savedName end
end)
state.saveNamedProfileCommand=function(requestedName)
    local name=tostring(requestedName or ""):match("^%s*(.-)%s*$")
    if name~="" and name:gsub("[^%w_%-]","")=="" then
        return false,"Use letters, numbers, _ or - in the profile name"
    end
    local ok,savedName=saveNamedProfile(saveProfileButton,name~="" and name or nil,true)
    if not ok then return false,writefile and "Profile save failed" or "File API unavailable" end
    activeProfileName=savedName
    profileNameBox.Text=savedName
    return true,savedName
end
loadNamedProfile = function(button, preferRememberedLayout)
    local originalButtonText=button.Text
    local profilePath=getProfilePath()
    if not readfile then button.Text="File API unavailable"; return end
    local function decodeProfile(path)
        if isfile and not isfile(path) then return false,nil end
        return pcall(function() return HttpService:JSONDecode(readfile(path)) end)
    end
    local ok,payload=decodeProfile(profilePath)
    local recovered=false
    if not ok or type(payload)~="table" then
        ok,payload=decodeProfile(profilePath:gsub("%.json$","_backup.json")); recovered=ok and type(payload)=="table"
    end
    if not ok or type(payload)~="table" then button.Text="Profile invalid/missing"; notifyLucid("Profile load failed",profileNameBox.Text,Color3.fromRGB(230,90,105)); return end
    if state.wormBatMacroApi then state.wormBatMacroApi.stop("Profile loaded") end
    local profileVersion=tonumber(payload.version or 0)
    for key,value in pairs(payload.values or {}) do
        local legacyExploiterColor=profileVersion<6 and key=="exploiterHighlightColor"
        if legacyExploiterColor then
            state.highPriorityHighlightColor=value
        elseif state[key]~=nil and not (key=="accentTheme" and profileVersion<5) then
            state[key]=value
        end
    end
    if state.applyAccentTheme then state.applyAccentTheme(state.accentTheme) end
    if state.hitboxApi then
        state.hitboxApi.setExcludedEntries(payload.hitboxExclusions)
        state.hitboxApi.update()
    end
    if state.yellowHighlightApi.refreshColor then state.yellowHighlightApi.refreshColor() end
    if state.pinkHighlightApi.refreshColor then state.pinkHighlightApi.refreshColor() end
    if state.blackHighlightApi.refreshColor then state.blackHighlightApi.refreshColor() end
    if state.orangeHighlightApi.refreshColor then state.orangeHighlightApi.refreshColor() end
    if type(payload.lighting)=="table" and type(payload.lighting.playerLightEnabled)=="boolean" then
        state.playerLightEnabled=payload.lighting.playerLightEnabled
    end
    local function updateText(control,value)
        if control and control.Parent then control.Text=tostring(value) end
    end
    updateText(wsBox,state.walkspeedValue); updateText(jhBox,state.jumpHeightValue)
    updateText(autoclickIntervalBox,string.format("%.3g",math.max(1,(tonumber(state.autoclickInterval) or 0.001)*1000)))
    if state.autoclickMode~="Mouse" and state.autoclickMode~="Tool" and state.autoclickMode~="Center" then
        state.autoclickMode="Hybrid"
    end
    if autoclickModeButton and autoclickModeButton.Parent then autoclickModeButton.Text="AutoClick Mode: "..state.autoclickMode end
    updateText(zoomBox,state.maxZoomValue); updateText(flySpeedBox,state.flySpeed); updateText(freecamSpeedBox,state.freecamSpeed)
    if state.cameraShakeStrength~="Light" and state.cameraShakeStrength~="Medium" and state.cameraShakeStrength~="Strong" then
        state.cameraShakeStrength="Strong"
    end
    if shakeStrengthButton and shakeStrengthButton.Parent then shakeStrengthButton.Text="Camera Shake Strength: "..state.cameraShakeStrength end
    if state.emoteAdvancedRefresh then state.emoteAdvancedRefresh() end
    updateText(fovBox,state.fovValue); updateText(flingLinearBox,state.antiFlingLinear)
    updateText(flingAngularBox,state.antiFlingAngular); updateText(fogBox,state.fogEndValue)
    updateText(clockBox,state.nightClockTime); updateText(lightRangeBox,state.playerLightRange)
    updateText(lightPowerBox,state.playerLightPower); updateText(spawnDelayBox,state.spawnpointDelay)
    if state.refreshTowerDoorIntervalBox then state.refreshTowerDoorIntervalBox() end
    if state.wormBatMacroApi then state.wormBatMacroApi.refreshInterval() end
    if antiPushStrengthButton and antiPushStrengthButton.Parent then
        antiPushStrengthButton.Text="Anti Push Strength: "..tostring(state.antiPushStrength)
    end
    if highlightStyleButton and highlightStyleButton.Parent then
        if state.espHighlightStyle~="Soft" then state.espHighlightStyle="Hard" end
        highlightStyleButton.Text="Highlight Style: "..state.espHighlightStyle
    end
    state.setEmotePlaybackSpeed(state.emoteSpeed)
    updateText(emoteSyncToleranceBox,string.format("%.2f",state.emoteSyncTolerance))
    if gotoApi.setOffset then gotoApi.setOffset(state.gotoOffsetX,state.gotoOffsetY,state.gotoOffsetZ) end
    if gotoApi.setForwardBackStuds then gotoApi.setForwardBackStuds(state.gotoForwardBackStuds) end
    if gotoApi.setLoopDirection and state.loopGotoDirection then gotoApi.setLoopDirection(state.loopGotoDirection) end
    -- Safe startup: remembered toggle states are intentionally not activated.
    -- Import favorites from older profile files once, without replacing the
    -- global collection or tying it to this profile/place.
    mergeLegacyEmoteFavorites(payload.emoteFavorites)
    if state.yellowHighlightApi.setNames then state.yellowHighlightApi.setNames(payload.yellowHighlights or {}) end
    if state.pinkHighlightApi.setNames then state.pinkHighlightApi.setNames(payload.pinkHighlights or {}) end
    if state.blackHighlightApi.setNames then state.blackHighlightApi.setNames(payload.blackHighlights or {}) end
    if state.orangeHighlightApi.setNames then state.orangeHighlightApi.setNames(payload.exploiterHighlights or {}) end
    if state.namedPlayerHiderApi and state.namedPlayerHiderApi.setNames then state.namedPlayerHiderApi.setNames(payload.hiddenNamedPlayers or {}) end
    for name,setter in pairs(favoriteRegistry or {}) do setter((payload.favorites or {})[name]==true) end
    for name,value in pairs(payload.keybinds or {}) do
        local legacyDefault=tonumber(payload.version or 0)<4 and ((name=="Fly" and value=="F")
            or (name=="Noclip" and value=="N") or (name=="Freecam" and value=="P"))
        local key=nil
        if name=="Bat Macro" and (value=="MouseButton1" or value=="MouseButton2" or value=="MouseButton3") then
            key=Enum.UserInputType[value]
        else
            key=not legacyDefault and value~="Unbound" and Enum.KeyCode[value] or nil
        end
        if name=="Bat Macro" and (key==Enum.KeyCode.Escape or key==Enum.KeyCode.End
            or key==Enum.KeyCode.RightAlt or key==Enum.KeyCode.Unknown) then key=nil end
        shortcutKeys[name]=key
        if shortcutBoxes and shortcutBoxes[name] then shortcutBoxes[name].Text=key and key.Name or "" end
    end
    local interface=payload.interface or {}
    if type(interface.opacity)=="number" then setOpacity(math.floor(math.clamp(interface.opacity,0,1)*100+0.5)) end
    if type(interface.xScale)=="number" and type(interface.xOffset)=="number"
        and type(interface.yScale)=="number" and type(interface.yOffset)=="number" then
        mainFrame.Position=UDim2.new(interface.xScale,interface.xOffset,interface.yScale,interface.yOffset)
    end
    if state.lucidDock and type(interface.dockXScale)=="number" and type(interface.dockXOffset)=="number"
        and type(interface.dockYScale)=="number" and type(interface.dockYOffset)=="number" then
        state.lucidDock.Position=UDim2.new(interface.dockXScale,interface.dockXOffset,interface.dockYScale,interface.dockYOffset)
    end
    if type(interface.width)=="number" and type(interface.height)=="number" then
        mainExpandedSize=UDim2.new(0,math.max(270,interface.width),0,math.max(180,interface.height))
        if not minimized then mainFrame.Size=mainExpandedSize end
    end
    if type(interface.minimized)=="boolean" then
        minimized=interface.minimized; content.Visible=not minimized; mainResizeHandle.Visible=not minimized
        mainFrame.Size=minimized and UDim2.new(0,mainExpandedSize.X.Offset,0,36) or mainExpandedSize
        minimizeBtn.Text=minimized and "+" or "-"
    end
    for name,isOpen in pairs(payload.categories or {}) do
        local meta=categoryMeta[name]
        if meta and meta.setOpen and type(isOpen)=="boolean" then meta.setOpen(isOpen) end
    end
    if state.prepareSavedInspector then state.prepareSavedInspector(payload.windows) end
    for _,detachable in ipairs(detachableWindows or {}) do
        local saved=(payload.windows or {})[detachable.window.Name]
        if type(saved)=="table" then
            if not preferRememberedLayout or not state.detachedWindowLayout.hasSaved(detachable.window.Name) then
                state.detachedWindowLayout.apply(detachable,saved)
            end
            if detachable.setPinned then detachable.setPinned(saved.pinned==true) end
            if detachable.setDetached then detachable.setDetached(saved.detached==true) end
            if detachable.setMinimized and type(saved.minimized)=="boolean" then detachable.setMinimized(saved.minimized) end
        end
    end
    table.clear(waypoints)
    local savedWaypoints=(payload.waypointsByPlace or {})[tostring(game.PlaceId)] or {}
    for name, components in pairs(savedWaypoints) do
        if type(name)=="string" and type(components)=="table" and #components==12 then
            local valid=true
            for index=1,12 do
                if type(components[index])~="number" then valid=false; break end
            end
            if valid then waypoints[name]=CFrame.new(unpack(components)) end
        end
    end
    refreshWaypointDropdown()
    -- Apply only changed feature states. Replaying every callback (especially
    -- ESP, lighting and physics features) causes a large load-time stall.
    local toggleNames={}
    for name in pairs(toggleRegistry or {}) do table.insert(toggleNames,name) end
    table.sort(toggleNames)
    for _,name in ipairs(toggleNames) do
        local savedToggle=(payload.toggles or {})[name]
        if name=="Hold Mouse 1" or name=="Hold Mouse 2" then savedToggle=nil end
        if name=="Bat Click + Re-equip" then savedToggle=nil end
        if savedToggle==nil and name=="Noclip" then
            savedToggle=(payload.toggles or {})["Enable Noclip"]
        end
        if savedToggle~=nil then
            local desired=savedToggle==true
            if activeFeatures[name]~=desired then pcall(toggleRegistry[name],desired,true) end
        end
    end
    local savedLighting=payload.lighting
    if type(savedLighting)=="table" then pcall(function()
        if type(savedLighting.brightness)=="number" then Lighting.Brightness=savedLighting.brightness end
        if type(savedLighting.exposure)=="number" then Lighting.ExposureCompensation=savedLighting.exposure end
        if type(savedLighting.clockTime)=="number" then Lighting.ClockTime=savedLighting.clockTime end
        if type(savedLighting.fogStart)=="number" then Lighting.FogStart=savedLighting.fogStart end
        if type(savedLighting.fogEnd)=="number" then Lighting.FogEnd=savedLighting.fogEnd end
        if type(savedLighting.ambient)=="table" and #savedLighting.ambient==3 then
            Lighting.Ambient=Color3.new(unpack(savedLighting.ambient))
        end
        if type(savedLighting.outdoorAmbient)=="table" and #savedLighting.outdoorAmbient==3 then
            Lighting.OutdoorAmbient=Color3.new(unpack(savedLighting.outdoorAmbient))
        end
    end) end
    applySavedComfortPreset()
    if state.playerLightEnabled then applyPlayerLight() else removePlayerLight() end
    button.Text="Profile loaded — settings restored"
    activeProfileName=profileNameBox.Text
    notifyLucid(recovered and "Profile recovered from backup" or "Profile loaded",profileNameBox.Text,
        recovered and Color3.fromRGB(235,175,70) or Color3.fromRGB(75,210,120))
    task.delay(1.5,function()
        if button.Parent and button.Text=="Profile loaded — settings restored" then button.Text=originalButtonText end
    end)
end
state.persistHighlightChange=function(playerName,highlightType,removed)
    local profileName=activeProfileName
    local saved=profileName and saveNamedProfile(nil,profileName,true,true) or false
    local message=tostring(playerName)..(removed and " removed from " or " added to ")..tostring(highlightType).." highlights"
    if profileName then
        message=message..(saved and " • saved to " or " • could not save to ")..profileName
    else
        message=message.." • no profile loaded"
    end
    notifyLucid(removed and "Highlight removed" or "Highlight added",message,saved and Color3.fromRGB(75,210,120) or Color3.fromRGB(235,175,70))
end
local loadProfileButton=actionButton("Load Named Profile", function(button) loadNamedProfile(button) end)
loadProfileButton.Name="LoadNamedProfileButton"
local AUTO_PROFILE_PATH="LucidPanel/auto_profiles.json"
local autoProfileStatus=create("TextLabel",{Size=UDim2.new(1,0,0,24),BackgroundTransparency=1,
    Text="Auto profile: none",TextColor3=Color3.fromRGB(155,145,175),TextSize=10,Font=Enum.Font.Gotham,
    TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=nextOrder(),Parent=currentSection})
local function readAutoProfiles()
    if not readfile or (isfile and not isfile(AUTO_PROFILE_PATH)) then return {byPlace={}} end
    local ok,data=pcall(function() return HttpService:JSONDecode(readfile(AUTO_PROFILE_PATH)) end)
    if not ok or type(data)~="table" then return {byPlace={}} end
    data.byPlace=type(data.byPlace)=="table" and data.byPlace or {}
    return data
end
local function writeAutoProfiles(data)
    if not writefile then return false end
    pcall(function() if makefolder and (not isfolder or not isfolder("LucidPanel")) then makefolder("LucidPanel") end end)
    local ok,encoded=pcall(function() return HttpService:JSONEncode(data) end)
    return ok and pcall(writefile,AUTO_PROFILE_PATH,encoded)
end
local function refreshAutoProfileStatus()
    local data=readAutoProfiles()
    local assigned=data.byPlace[tostring(game.PlaceId)]
    autoProfileStatus.Text="Auto profile: "..tostring(assigned or data.fallback or "none")..(assigned and " (this game)" or (data.fallback and " (fallback)" or ""))
end
renameProfile=function(name,newName)
    if newName:find("[^%w_ %-]") or newName:lower():match("_backup$") then
        return false,"Use letters, numbers, spaces, hyphens or underscores. The _backup ending is reserved."
    end
    if name:lower()==newName:lower() then return false,"Choose a name that differs by more than capitalization" end
    if not (isfile and readfile and writefile and delfile) then return false,"Profile file APIs are unavailable" end
    local oldPath=getProfilePath(name)
    local newPath=getProfilePath(newName)
    local oldBackup=oldPath:gsub("%.json$","_backup.json")
    local newBackup=newPath:gsub("%.json$","_backup.json")
    if isfile(newPath) or isfile(newBackup) then return false,"Name already exists" end
    local created={}
    local function copyFile(source,destination)
        local contents=readfile(source)
        table.insert(created,destination)
        writefile(destination,contents)
        assert(readfile(destination)==contents)
    end
    local function discardCopies()
        for _,path in ipairs(created) do pcall(delfile,path) end
    end
    local copied=pcall(function()
        copyFile(oldPath,newPath)
        if isfile(oldBackup) then copyFile(oldBackup,newBackup) end
    end)
    if not copied then discardCopies(); return false,"Could not copy the saved profile" end
    local previous=readAutoProfiles()
    local updated=table.clone(previous)
    updated.byPlace=table.clone(previous.byPlace)
    local changed=false
    for place,assigned in pairs(updated.byPlace) do
        if assigned==name then updated.byPlace[place]=newName; changed=true end
    end
    if updated.fallback==name then updated.fallback=newName; changed=true end
    if changed and not writeAutoProfiles(updated) then
        discardCopies()
        return false,"Could not update the auto-load assignments"
    end
    pcall(delfile,oldPath)
    if isfile(oldPath) then
        if not changed or writeAutoProfiles(previous) then discardCopies() end
        return false,"Could not remove the original profile file"
    end
    if isfile(oldBackup) then pcall(delfile,oldBackup) end
    if activeProfileName==name then activeProfileName=newName end
    if profileNameBox.Text==name then profileNameBox.Text=newName end
    refreshAutoProfileStatus()
    refreshProfileList()
    return true,"Renamed to "..newName
end
actionButton("Auto-load Selected Profile for This Game",function(button)
    local _,selected=getProfilePath()
    local data=readAutoProfiles(); data.byPlace[tostring(game.PlaceId)]=selected
    local ok=writeAutoProfiles(data); refreshAutoProfileStatus(); button.Text=ok and "Game auto profile assigned" or "Assignment failed"
end)
actionButton("Set Selected as Global Fallback",function(button)
    local _,selected=getProfilePath()
    local data=readAutoProfiles(); data.fallback=selected
    local ok=writeAutoProfiles(data); refreshAutoProfileStatus(); button.Text=ok and "Global fallback assigned" or "Assignment failed"
end)
actionButton("Clear This Game Auto Profile",function(button)
    local data=readAutoProfiles(); data.byPlace[tostring(game.PlaceId)]=nil
    local ok=writeAutoProfiles(data); refreshAutoProfileStatus(); button.Text=ok and "Game assignment cleared" or "Clear failed"
end,Color3.fromRGB(85,48,62))
refreshAutoProfileStatus()
state.autoLoadAssignedProfile=function()
    local data=readAutoProfiles()
    local assigned=data.byPlace[tostring(game.PlaceId)] or data.fallback
    if assigned and tostring(assigned)~="" then
        profileNameBox.Text=tostring(assigned)
        loadNamedProfile(loadProfileButton,true)
    end
end
actionButton("Export Profile to Clipboard",function(button)
    local path=getProfilePath()
    if readfile and setclipboard and (not isfile or isfile(path)) then
        local ok,data=pcall(readfile,path)
        if ok then setclipboard(data); button.Text="Profile exported" else button.Text="Export failed" end
    else button.Text="Save profile first" end
end)
actionButton("Import Profile from Text Box",function(button)
    if not writefile then button.Text="File API unavailable"; return end
    local text=profileNameBox.Text
    local ok=pcall(function() HttpService:JSONDecode(text) end)
    if not ok then button.Text="Paste JSON in name box"; return end
    pcall(function() if makefolder and (not isfolder or not isfolder("LucidPanel")) then makefolder("LucidPanel") end end)
    local path="LucidPanel/profile_imported.json"
    local wrote=pcall(writefile,path,text)
    if wrote then profileNameBox.Text="imported"; button.Text="Imported; press Load" else button.Text="Import failed" end
end)
do
    local label="Delete Selected Profile"
    local pending
    local deleteButton=actionButton(label,function() requestProfileDeletion(profileNameBox.Text) end,Color3.fromRGB(90,48,60))
    local function clearConfirmation()
        local rowButton=pending and pending.rowButton
        if rowButton and rowButton.Parent then rowButton.BackgroundColor3=profileDeleteColor end
        pending=nil
    end
    requestProfileDeletion=function(name,rowButton)
        -- List names are parsed from the actual filenames in the profile folder.
        local path=rowButton and ("LucidPanel/profile_"..name..".json") or getProfilePath(name)
        if not delfile or (isfile and not isfile(path)) then
            clearConfirmation()
            deleteButton.Text="Delete API/file unavailable"
            if rowButton then notifyLucid("Profile not deleted",deleteButton.Text,Color3.fromRGB(230,90,105)) end
            return
        end
        if not pending or pending.path~=path or pending.name~=name or pending.rowButton~=rowButton then
            clearConfirmation()
            local request={path=path,name=name,rowButton=rowButton}
            pending=request
            deleteButton.Text="Are you sure?"
            if rowButton then
                rowButton.BackgroundColor3=Color3.fromRGB(218,49,71)
                notifyLucid("Are you sure?","Click the same X again to delete "..name,Color3.fromRGB(230,175,70))
            end
            task.delay(8,function()
                if pending~=request then return end
                clearConfirmation()
                if deleteButton.Parent then deleteButton.Text=label end
            end)
            return
        end

        clearConfirmation()
        local ok=pcall(delfile,path)
        deleteButton.Text=ok and "Profile deleted" or "Delete failed"
        if rowButton and not ok then notifyLucid("Profile not deleted",name,Color3.fromRGB(230,90,105)) end
        if ok then refreshProfileList() end
    end
    track(profileNameBox:GetPropertyChangedSignal("Text"):Connect(function()
        clearConfirmation()
        deleteButton.Text=label
    end))
end

sectionLabel("Window & Performance Manager",nextOrder())
actionButton("Show Lucid Dock",function() state.setLucidDockMode("expanded") end)
createToggle("Low Performance Mode",nextOrder(),false,function(on)
    state.lowPerformanceMode=on
    notifyLucid("Performance mode",on and "Reduced update frequency enabled" or "Normal update frequency restored",
        on and Color3.fromRGB(235,175,70) or Color3.fromRGB(75,210,120))
end)
createToggle("Disable 3D Rendering",nextOrder(),false,function(on)
    local ok=pcall(function() RunService:Set3dRenderingEnabled(not on) end)
    state.rendering3dDisabled=ok and on or false
    if ok then
        notifyLucid("3D rendering",on and "World rendering disabled; scripts remain active" or "World rendering restored",
            on and Color3.fromRGB(235,175,70) or Color3.fromRGB(75,210,120))
    else
        notifyLucid("3D rendering unavailable","This executor cannot control 3D rendering",Color3.fromRGB(230,90,105))
    end
end)
addCleanup(function()
    state.rendering3dDisabled=false
    pcall(function() RunService:Set3dRenderingEnabled(true) end)
end)
actionButton("Show All Detached Windows",function(button)
    local shown=0
    for _,item in ipairs(detachableWindows) do
        if item.isDetached() and item.window and item.window.Parent then item.window.Visible=true; shown=shown+1 end
    end
    button.Text="Shown: "..shown
end)
actionButton("Reset Off-screen Windows",function(button)
    local camera=workspace.CurrentCamera; local viewport=camera and camera.ViewportSize or Vector2.new(1280,720)
    mainFrame.Position=UDim2.new(0.5,-mainFrame.AbsoluteSize.X/2,0.5,-mainFrame.AbsoluteSize.Y/2)
    local index=0
    for _,item in ipairs(detachableWindows) do
        local window=item.window
        if window and window.Parent then
            local p=window.AbsolutePosition; local s=window.AbsoluteSize
            if p.X+s.X<20 or p.Y+s.Y<20 or p.X>viewport.X-20 or p.Y>viewport.Y-20 then
                index=index+1; window.Position=UDim2.new(0,20+((index-1)%4)*35,0,50+((index-1)%6)*30)
            end
        end
    end
    button.Text="Off-screen windows recovered"
end)
actionButton("Snap Detached Windows to Edges",function(button)
    local camera=workspace.CurrentCamera; local viewport=camera and camera.ViewportSize or Vector2.new(1280,720)
    for _,item in ipairs(detachableWindows) do
        local window=item.window
        if item.isDetached() and window and window.Visible then
            local p=window.AbsolutePosition; local s=window.AbsoluteSize
            local x=(p.X+s.X/2)<viewport.X/2 and 8 or math.max(8,viewport.X-s.X-8)
            local top=state.windowSafeTop(window.Parent)
            local y=math.clamp(p.Y,top,math.max(top,window.Parent.AbsoluteSize.Y-s.Y-8))
            window.Position=UDim2.new(0,x,0,y)
        end
    end
    button.Text="Detached windows snapped"
end)
end

-- Panic is also bound to End. It turns off intrusive features and repairs physics.
local function panicReset()
    for name, setter in pairs(toggleRegistry) do
        if name ~= "Return Where I Died" then pcall(setter, false) end
    end
    state.flyEnabled=false; state.freecamEnabled=false; state.noclipEnabled=false; state.airWalkEnabled=false
    restoreNoclipCollisions(); destroyPlatform()
    local char=LocalPlayer.Character; local h=char and char:FindFirstChildOfClass("Humanoid")
    local root=char and char:FindFirstChild("HumanoidRootPart")
    if h then h.PlatformStand=false; h.Sit=false; h:ChangeState(Enum.HumanoidStateType.GettingUp) end
    if root then root.Anchored=false; root.AssemblyLinearVelocity=Vector3.zero; root.AssemblyAngularVelocity=Vector3.zero end
end
actionButton("PANIC / Reset Features [End]", function(button)
    panicReset(); button.Text="Reset complete"; task.delay(1,function() if button.Parent then button.Text="PANIC / Reset Features [End]" end end)
end, Color3.fromRGB(145,50,65))
actionButton("Undo Last Change",function(button)
    local ok,message=state.undoLast()
    notifyLucid(ok and "Undo complete" or "Undo unavailable",message,
        ok and Color3.fromRGB(75,210,120) or Color3.fromRGB(235,175,70))
    button.Text=message; task.delay(1.2,function() if button.Parent then button.Text="Undo Last Change" end end)
end)
sectionLabel("Quick Keybinds", nextOrder())
local function findShortcutKey(text,allowMouse)
    local requested=tostring(text or ""):match("^%s*(.-)%s*$"):lower():gsub("[%s_%-]","")
    if requested=="" then return nil end
    if allowMouse then
        local mouseAliases={mouse1="MouseButton1",mousebutton1="MouseButton1",leftclick="MouseButton1",
            mouse2="MouseButton2",mousebutton2="MouseButton2",rightclick="MouseButton2",
            mouse3="MouseButton3",mousebutton3="MouseButton3",middleclick="MouseButton3"}
        if mouseAliases[requested] then return Enum.UserInputType[mouseAliases[requested]] end
    end
    local aliases={pgup="pageup",pgdn="pagedown",del="delete",ins="insert",
        back="browserback",backwards="browserback",forward="browserforward",forwards="browserforward"}
    requested=aliases[requested] or requested
    for _,keyCode in ipairs(Enum.KeyCode:GetEnumItems()) do
        if keyCode.Name:lower():gsub("[%s_%-]","")==requested then return keyCode end
    end
    if requested=="browserback" then return Enum.KeyCode.Backspace end
    return nil
end
for _, name in ipairs({"Fly","Noclip","Freecam","Unlock Mouse","Migraine","Photo Mode","Character Recovery","Loop Go To","Bat Macro"}) do
    if name~="Bat Macro" or game.PlaceId==136070094363960 then
    local shortcutRow = rowFrame(nextOrder(), 30)
    create("TextLabel", {
        Size=UDim2.new(0.49,-6,1,0), BackgroundTransparency=1, Text=name,
        TextColor3=Color3.fromRGB(205,200,215), TextSize=11, Font=Enum.Font.Gotham,
        TextXAlignment=Enum.TextXAlignment.Left, Parent=shortcutRow,
    })
    local box = styledBox(shortcutRow, { Size=UDim2.new(0.51,-50,0,26), Position=UDim2.new(0.49,0,0.5,-13),
        Text=shortcutKeys[name] and shortcutKeys[name].Name or "", PlaceholderText="Unbound" })
    shortcutBoxes[name]=box
    local clearButton=create("TextButton", {
        Size=UDim2.new(0,44,0,24), Position=UDim2.new(1,-44,0.5,-12),
        BackgroundColor3=Color3.fromRGB(75,48,62), BorderSizePixel=0, Text="Clear",
        TextColor3=Color3.fromRGB(235,215,225), TextSize=10, Font=Enum.Font.GothamSemibold,
        Parent=shortcutRow,
    })
    create("UICorner", { CornerRadius=UDim.new(0,5), Parent=clearButton })
    clearButton.MouseButton1Click:Connect(function()
        shortcutKeys[name]=nil
        box.Text=""
    end)
    box.Focused:Connect(function()
        state.shortcutListeningName=name
        state.shortcutListeningBox=box
        box.Text=name=="Bat Macro" and "Key or mouse..." or "Press a key..."
    end)
    box.FocusLost:Connect(function()
        if state.shortcutListeningName==name then
            state.shortcutListeningName=nil
            state.shortcutListeningBox=nil
        end
        local key=findShortcutKey(box.Text,name=="Bat Macro")
        if key and key ~= Enum.KeyCode.Unknown and key ~= Enum.KeyCode.RightAlt and key ~= Enum.KeyCode.End
            and not (name=="Bat Macro" and key==Enum.KeyCode.Escape) then
            shortcutKeys[name]=key
        end
        box.Text=shortcutKeys[name] and shortcutKeys[name].Name or ""
    end)
    if name=="Bat Macro" then
        create("TextLabel",{Size=UDim2.new(1,0,0,34),BackgroundTransparency=1,
            Text="Mouse1/2/3 supported. Side buttons: map to a key\n(e.g. F7) in your mouse software, then bind that key.",
            TextWrapped=true,TextColor3=Color3.fromRGB(145,180,155),TextSize=10,Font=Enum.Font.Gotham,
            LayoutOrder=nextOrder(),Parent=currentSection})
    end
    end
end
track(UserInputService.InputBegan:Connect(function(input,processed)
    if not state.shortcutListeningName or not state.shortcutListeningBox then return end
    local mouseBind=state.shortcutListeningName=="Bat Macro" and not processed
        and (input.UserInputType==Enum.UserInputType.MouseButton1
            or input.UserInputType==Enum.UserInputType.MouseButton2 or input.UserInputType==Enum.UserInputType.MouseButton3)
    if input.UserInputType~=Enum.UserInputType.Keyboard and not mouseBind then return end
    local key=mouseBind and input.UserInputType or input.KeyCode
    if key==Enum.KeyCode.Unknown then return end
    if key==Enum.KeyCode.Escape then
        state.shortcutListeningBox.Text=shortcutKeys[state.shortcutListeningName] and shortcutKeys[state.shortcutListeningName].Name or ""
    elseif key~=Enum.KeyCode.RightAlt and key~=Enum.KeyCode.End then
        shortcutKeys[state.shortcutListeningName]=key
        state.shortcutListeningBox.Text=key.Name
        state.shortcutCaptureUntil=os.clock()+0.25
    end
    local capturedBox=state.shortcutListeningBox
    state.shortcutListeningName=nil
    state.shortcutListeningBox=nil
    task.defer(function() if capturedBox and capturedBox.Parent then capturedBox:ReleaseFocus() end end)
end))

do
    useCategory("Misc")
    sectionLabel("Chat",nextOrder())
    local starterGui=game:GetService("StarterGui")
    local chatType=Enum.CoreGuiType.Chat
    local previousState
    local readToggle,setToggle
    local function setChatHidden(hidden)
        if hidden==(previousState~=nil) then return true end
        return pcall(function()
            if hidden then
                local wasEnabled=starterGui:GetCoreGuiEnabled(chatType)
                starterGui:SetCoreGuiEnabled(chatType,false)
                previousState=wasEnabled
            else
                starterGui:SetCoreGuiEnabled(chatType,previousState)
                previousState=nil
            end
        end)
    end
    local getEnabled,_,setEnabled=createToggle("Hide Roblox Chat",nextOrder(),false,function(hidden)
        if setChatHidden(hidden) then return end
        notifyLucid("Roblox Chat","Could not change chat visibility",Color3.fromRGB(230,90,105))
        task.defer(function()
            if screenGui.Parent and readToggle()==hidden then setToggle(previousState~=nil,true) end
        end)
    end)
    readToggle,setToggle=getEnabled,setEnabled
    addCleanup(function() setChatHidden(false) end)
end

do
    useCategory("Misc")
    sectionLabel("Interaction",nextOrder())
    local prompts=game:GetService("ProximityPromptService")
    local originalEnabled
    local function restore()
        if originalEnabled==nil then return end
        local enabled=originalEnabled
        originalEnabled=nil
        prompts.Enabled=enabled
    end
    createToggle("Hide Proximity Prompts",nextOrder(),false,function(hidden)
        if not hidden then restore(); return end
        if originalEnabled==nil then originalEnabled=prompts.Enabled end
        prompts.Enabled=false
    end)
    track(prompts:GetPropertyChangedSignal("Enabled"):Connect(function()
        if originalEnabled~=nil and prompts.Enabled then
            originalEnabled=true
            prompts.Enabled=false
        end
    end))
    addCleanup(restore)
end

-- General dynamic backpack cleaner. Tools are discovered from the live
-- Backpack/Character, so users never need to type internal tool names.
do
useCategory("Misc")
sectionLabel("Dynamic Backpack Cleaner",nextOrder())
local backpackCleanerSelections={}
local backpackCleanerDiscovered={}
local backpackCleanerOrder={}
local backpackCleanerAutoArrange=false
local backpackArrangeGeneration=0
local backpackArranging=false
local backpackRespawnGeneration=0
local backpackWaitingForRespawnTools=false
local backpackLastRespawnToolArrival=0
local BACKPACK_CLEANER_PATH="LucidPanel/backpack_cleaner.json"
local function readBackpackCleanerData()
    if not readfile or (isfile and not isfile(BACKPACK_CLEANER_PATH)) then return {byPlace={}} end
    local ok,data=pcall(function() return HttpService:JSONDecode(readfile(BACKPACK_CLEANER_PATH)) end)
    if not ok or type(data)~="table" then return {byPlace={}} end
    data.byPlace=type(data.byPlace)=="table" and data.byPlace or {}; return data
end
local function saveBackpackCleanerSelections()
    if not writefile then return end
    local data=readBackpackCleanerData(); data.byPlace[tostring(game.PlaceId)]={remove=backpackCleanerSelections,
        order=backpackCleanerOrder,autoArrange=backpackCleanerAutoArrange}
    pcall(function() if makefolder and (not isfolder or not isfolder("LucidPanel")) then makefolder("LucidPanel") end end)
    pcall(function() writefile(BACKPACK_CLEANER_PATH,HttpService:JSONEncode(data)) end)
end
do
    local saved=(readBackpackCleanerData().byPlace or {})[tostring(game.PlaceId)]
    if type(saved)=="table" and type(saved.remove)=="table" then
        for name,enabled in pairs(saved.remove) do if enabled==true then backpackCleanerSelections[name]=true end end
        if type(saved.order)=="table" then backpackCleanerOrder=saved.order end
        backpackCleanerAutoArrange=saved.autoArrange==true
    end
end
local backpackCleanerList=create("ScrollingFrame",{Size=UDim2.new(1,0,0,150),CanvasSize=UDim2.new(),
    AutomaticCanvasSize=Enum.AutomaticSize.Y,BackgroundColor3=Color3.fromRGB(29,27,39),
    BackgroundTransparency=0.2,BorderSizePixel=0,ScrollBarThickness=3,LayoutOrder=nextOrder(),Parent=currentSection})
create("UICorner",{CornerRadius=UDim.new(0,6),Parent=backpackCleanerList})
create("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,4),Parent=backpackCleanerList})

local function removeSelectedBackpackTool(object)
    if object and object:IsA("Tool") and backpackCleanerSelections[object.Name] then
        pcall(function() object:Destroy() end)
    end
end
local function discoverBackpackTools()
    local function inspect(container)
        if not container then return end
        for _,object in ipairs(container:GetChildren()) do
            if object:IsA("Tool") then backpackCleanerDiscovered[object.Name]=true end
        end
    end
    inspect(LocalPlayer:FindFirstChildOfClass("Backpack")); inspect(LocalPlayer.Character)
end
local function sweepSelectedBackpackTools()
    local function inspect(container)
        if not container then return end
        for _,object in ipairs(container:GetChildren()) do removeSelectedBackpackTool(object) end
    end
    inspect(LocalPlayer:FindFirstChildOfClass("Backpack")); inspect(LocalPlayer.Character)
end
local function arrangeBackpackTools()
    if not backpackCleanerAutoArrange or backpackArranging or #backpackCleanerOrder==0 then return end
    local backpack=LocalPlayer:FindFirstChildOfClass("Backpack"); if not backpack then return end
    backpackArranging=true
    local character=LocalPlayer.Character
    local humanoid=character and character:FindFirstChildOfClass("Humanoid")
    local originallyEquipped=character and character:FindFirstChildOfClass("Tool")
    if humanoid and originallyEquipped then humanoid:UnequipTools(); RunService.Heartbeat:Wait() end
    local rank={}; for index,name in ipairs(backpackCleanerOrder) do if rank[name]==nil then rank[name]=index end end
    local tools={}; for _,tool in ipairs(backpack:GetChildren()) do if tool:IsA("Tool") then table.insert(tools,tool) end end
    local originalTools={}; for index,tool in ipairs(tools) do originalTools[index]=tool end
    table.sort(tools,function(a,b)
        local ar,br=rank[a.Name] or math.huge,rank[b.Name] or math.huge
        return ar==br and a.Name:lower()<b.Name:lower() or ar<br
    end)
    local alreadyOrdered=true
    for index,tool in ipairs(tools) do
        if originalTools[index]~=tool then alreadyOrdered=false; break end
    end
    if alreadyOrdered then
        if humanoid and originallyEquipped and originallyEquipped.Parent==backpack then pcall(function() humanoid:EquipTool(originallyEquipped) end) end
        backpackArranging=false; return
    end
    for _,tool in ipairs(tools) do tool.Parent=nil end
    -- Core Backpack batches same-frame changes and can retain its old Slot
    -- table. Wait, then insert one Tool per frame to force deterministic slots.
    task.wait(0.12)
    for _,tool in ipairs(tools) do tool.Parent=backpack; RunService.Heartbeat:Wait() end
    if humanoid and originallyEquipped and originallyEquipped.Parent==backpack then pcall(function() humanoid:EquipTool(originallyEquipped) end) end
    backpackArranging=false
end
local function scheduleBackpackArrange()
    if not backpackCleanerAutoArrange or backpackArranging then return end
    backpackArrangeGeneration=backpackArrangeGeneration+1; local generation=backpackArrangeGeneration
    task.delay(0.45,function()
        if generation==backpackArrangeGeneration and screenGui.Parent then arrangeBackpackTools() end
    end)
end
local refreshBackpackCleanerList
refreshBackpackCleanerList=function()
    discoverBackpackTools()
    for _,child in ipairs(backpackCleanerList:GetChildren()) do
        if child:IsA("GuiObject") then child:Destroy() end
    end
    local names={}
    for name in pairs(backpackCleanerDiscovered) do table.insert(names,name) end
    table.sort(names,function(a,b) return a:lower()<b:lower() end)
    if #names==0 then
        create("TextLabel",{Size=UDim2.new(1,-4,0,28),BackgroundTransparency=1,Text="No tools detected yet",
            TextColor3=Color3.fromRGB(150,140,170),TextSize=11,Font=Enum.Font.Gotham,Parent=backpackCleanerList})
        return
    end
    for index,name in ipairs(names) do
        local selected=backpackCleanerSelections[name]==true
        local button=create("TextButton",{Size=UDim2.new(1,-4,0,30),BackgroundColor3=selected and Color3.fromRGB(55,135,82) or Color3.fromRGB(48,42,65),
            BorderSizePixel=0,Text=name..(selected and "  |  AUTO-REMOVE ON" or "  |  Keep"),
            TextColor3=selected and Color3.fromRGB(225,255,232) or Color3.fromRGB(225,220,235),
            TextSize=11,Font=Enum.Font.GothamSemibold,LayoutOrder=index,Parent=backpackCleanerList})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=button})
        button.MouseButton1Click:Connect(function()
            backpackCleanerSelections[name]=not backpackCleanerSelections[name] or nil
            saveBackpackCleanerSelections()
            refreshBackpackCleanerList()
            task.defer(sweepSelectedBackpackTools)
        end)
    end
end
actionButton("Refresh Detected Backpack Tools",function(button)
    refreshBackpackCleanerList(); button.Text="Tool list refreshed"
    task.delay(1,function() if button.Parent then button.Text="Refresh Detected Backpack Tools" end end)
end)
actionButton("Clear Backpack Auto-Remove List",function(button)
    table.clear(backpackCleanerSelections); saveBackpackCleanerSelections(); refreshBackpackCleanerList(); button.Text="Auto-remove list cleared"
    task.delay(1,function() if button.Parent then button.Text="Clear Backpack Auto-Remove List" end end)
end,Color3.fromRGB(85,48,62))
createToggle("Auto-arrange Saved Backpack Order",nextOrder(),backpackCleanerAutoArrange,function(on)
    backpackCleanerAutoArrange=on; saveBackpackCleanerSelections(); if on then scheduleBackpackArrange() end
end)
actionButton("Save Current Backpack Order",function(button)
    table.clear(backpackCleanerOrder)
    local backpack=LocalPlayer:FindFirstChildOfClass("Backpack")
    local character=LocalPlayer.Character
    local humanoid=character and character:FindFirstChildOfClass("Humanoid")
    if not backpack or not character or not humanoid then button.Text="Character/Backpack unavailable"; return end
    local originalEquipped=character:FindFirstChildOfClass("Tool")
    local slotKeys={Enum.KeyCode.One,Enum.KeyCode.Two,Enum.KeyCode.Three,Enum.KeyCode.Four,Enum.KeyCode.Five,
        Enum.KeyCode.Six,Enum.KeyCode.Seven,Enum.KeyCode.Eight,Enum.KeyCode.Nine,Enum.KeyCode.Zero}
    local recorded={}
    button.Text="Reading hotbar slots 1-0..."
    backpackArranging=true
    humanoid:UnequipTools(); RunService.Heartbeat:Wait()
    for _,keyCode in ipairs(slotKeys) do
        VirtualInputManager:SendKeyEvent(true,keyCode,false,game)
        VirtualInputManager:SendKeyEvent(false,keyCode,false,game)
        task.wait(0.08)
        local equipped=character:FindFirstChildOfClass("Tool")
        if equipped and not recorded[equipped.Name] then
            table.insert(backpackCleanerOrder,equipped.Name); recorded[equipped.Name]=true
        end
        humanoid:UnequipTools(); task.wait(0.03)
    end
    backpackArranging=false
    if backpack then
        for _,tool in ipairs(backpack:GetChildren()) do
            if tool:IsA("Tool") and not recorded[tool.Name] then table.insert(backpackCleanerOrder,tool.Name); recorded[tool.Name]=true end
        end
    end
    if originalEquipped and originalEquipped.Parent==backpack then
        pcall(function() humanoid:EquipTool(originalEquipped) end)
    end
    saveBackpackCleanerSelections()
    button.Text=#backpackCleanerOrder>0 and ("Saved: "..table.concat(backpackCleanerOrder," > ")) or "No tools to order"
end)
track(LocalPlayer.DescendantAdded:Connect(function(object)
    if not object:IsA("Tool") then return end
    backpackCleanerDiscovered[object.Name]=true
    if backpackWaitingForRespawnTools then backpackLastRespawnToolArrival=os.clock() end
    if backpackArranging then return end
    task.defer(function()
        removeSelectedBackpackTool(object)
        if backpackCleanerList.Parent then refreshBackpackCleanerList() end
    end)
end))
track(LocalPlayer.CharacterAdded:Connect(function()
    -- Persistent inventories arrive in waves. Wait until Tool arrivals have
    -- been quiet, then arrange exactly once for this respawn.
    backpackRespawnGeneration=backpackRespawnGeneration+1
    local generation=backpackRespawnGeneration
    backpackWaitingForRespawnTools=true; backpackLastRespawnToolArrival=os.clock()
    task.spawn(function()
        local started=os.clock()
        while generation==backpackRespawnGeneration and screenGui.Parent do
            if os.clock()-started>=1.5 and os.clock()-backpackLastRespawnToolArrival>=1 then
                backpackWaitingForRespawnTools=false
                arrangeBackpackTools()
                return
            end
            if os.clock()-started>=7 then
                backpackWaitingForRespawnTools=false
                arrangeBackpackTools()
                return
            end
            task.wait(0.2)
        end
    end)
end))
refreshBackpackCleanerList()
end

-- Place-specific obstacle cleanup for Climb Scary Worm Tower 3.
if game.PlaceId==136070094363960 then
    useCategory("Scary Worm Tower 3")
    do
    local function initializeEventProtections()
        -- EventClient / EventConfig from the user's dump. These protections
        -- affect this client only and do not stop the server's event or rewards.
        sectionLabel("Event Protections",nextOrder())
        state.wormEventLightingEnabled=false
        state.wormEventLightingActive=false
        state.wormBounceProtection=false
        state.wormEarthquakeProtection=false
        local replicated=game:GetService("ReplicatedStorage")
        local configModule,config=nil,nil
        local eventName=workspace:GetAttribute("ActiveEvent")
        if eventName=="" then eventName=nil end
        local disposed=false
        local lightingRecords={}
        local lightingConnections={}
        local writingLighting=false
        local cleanLightingMode=false
        local quakeTable,quakeOriginal=nil,nil
        local quakeFallback=false
        local beforeQuake=nil
        local remote,remoteConnection=nil,nil
        local bounceHumanoid,bounceConnection=nil,nil
        local bounceRoot,bounceCharacter=nil,nil
        local bounceChildConnections={}
        local mutedBounce={}
        local jumpConnection=nil
        local jumpRequestedAt=-math.huge
        local bounceGeneration=0
        local lastBounceScan=-math.huge
        local reconcile
        local normalLighting={Brightness=2,Ambient=Color3.new(0,0,0),OutdoorAmbient=Color3.fromRGB(70,70,70)}
        local normalAtmosphere={Density=0.437,Haze=1.46,Offset=0.408,Glare=0,
            Color=Color3.fromRGB(250,250,244),Decay=Color3.fromRGB(214,214,214)}
        local sunRays=Lighting:FindFirstChild("SunRays")
        local normalSunRays=not sunRays or sunRays.Enabled
        local statusRow=rowFrame(nextOrder(),60)
        local status=create("TextLabel",{Size=UDim2.fromScale(1,1),BackgroundTransparency=1,Text="Event protections: off",
            TextWrapped=true,TextSize=10,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,
            TextColor3=Color3.fromRGB(180,175,195),Parent=statusRow})
        local function loadConfig()
            local module=replicated:FindFirstChild("EventConfig")
            if module==configModule and config then return end
            if not module or not module:IsA("ModuleScript") then return end
            local ok,value=pcall(require,module)
            if not ok or type(value)~="table" then return end
            configModule=module; config=value
            for key in pairs(normalLighting) do
                if type(value.NormalLighting)=="table" and value.NormalLighting[key]~=nil then
                    normalLighting[key]=value.NormalLighting[key]
                end
            end
            for key in pairs(normalAtmosphere) do
                if type(value.NormalAtmosphere)=="table" and value.NormalAtmosphere[key]~=nil then
                    normalAtmosphere[key]=value.NormalAtmosphere[key]
                end
            end
        end
        local function updateStatus()
            local bounce=state.wormBounceProtection and (eventName=="BouncyFloors"
                and (#mutedBounce>0 and "handler muted" or "landing fallback") or "ready") or "off"
            local quake=(state.wormEarthquakeProtection or state.noCameraShake)
                and (eventName=="Earthquake" and (quakeTable and "amplitude zero" or "camera filter") or "ready") or "off"
            local text="Event: "..tostring(eventName or "None").." | Lighting: "
                ..(state.wormCleanLightingEnabled and "clean / always on" or (state.wormAlwaysEventLightingEnabled
                    and "Lights Out look / always on" or (state.wormEventLightingActive
                    and "normal / fog zero" or (state.wormEventLightingEnabled and "ready" or "off"))))
                .."\nBounce: "..bounce.." | Earthquake: "..quake
                .."\nParty: "..(state.wormPartyProtectionActive and "zoom / roll / tint blocked"
                    or (state.wormPartyProtection and "ready" or "off"))
            if status.Text~=text then status.Text=text end
        end
        local function initializePartyProtection()
            -- EventPartyMode runs at Camera+3, multiplying only camera roll
            -- and writing FOV/PartyModeCC. Bracket it without unbinding it.
            state.wormPartyProtection=false
            state.wormPartyProtectionActive=false
            local normalFovs=setmetatable({},{__mode="k"})
            local observedCamera,cameraFovConnection=nil,nil
            local beforeParty=nil
            local effects={}
            local effectAdded=nil
            local writingEffect=false
            local function targetFov(camera)
                if state.fovLocked then return state.fovValue end
                return normalFovs[camera] or state.fovValue or 70
            end
            local function observeCamera()
                if cameraFovConnection then cameraFovConnection:Disconnect(); cameraFovConnection=nil end
                observedCamera=workspace.CurrentCamera
                if not observedCamera then return end
                local camera=observedCamera
                if eventName~="PartyMode" then normalFovs[camera]=camera.FieldOfView end
                cameraFovConnection=camera:GetPropertyChangedSignal("FieldOfView"):Connect(function()
                    if not disposed and eventName~="PartyMode" then normalFovs[camera]=camera.FieldOfView end
                end)
            end
            local function watchEffect(item)
                if not item:IsA("ColorCorrectionEffect") or item.Name~="PartyModeCC" or effects[item] then return end
                local record={enabled=item.Enabled}
                effects[item]=record
                record.connection=item:GetPropertyChangedSignal("Enabled"):Connect(function()
                    if disposed or writingEffect or not state.wormPartyProtectionActive or not item.Parent then return end
                    record.enabled=item.Enabled
                    if item.Enabled then
                        writingEffect=true; item.Enabled=false; writingEffect=false
                    end
                end)
                if item.Enabled then writingEffect=true; item.Enabled=false; writingEffect=false end
            end
            local function stopParty()
                if state.wormPartyProtectionActive then
                    RunService:UnbindFromRenderStep("LucidPartyBefore")
                    RunService:UnbindFromRenderStep("LucidPartyAfter")
                    local camera=workspace.CurrentCamera
                    if camera then camera.FieldOfView=targetFov(camera) end
                end
                state.wormPartyProtectionActive=false; beforeParty=nil
                if effectAdded then effectAdded:Disconnect(); effectAdded=nil end
                for item,record in pairs(effects) do
                    record.connection:Disconnect()
                    if item.Parent then pcall(function() item.Enabled=record.enabled end) end
                end
                table.clear(effects)
            end
            local function updateParty()
                local wanted=not disposed and state.wormPartyProtection and eventName=="PartyMode"
                if not wanted then stopParty(); return end
                if state.wormPartyProtectionActive then return end
                state.wormPartyProtectionActive=true
                for _,item in ipairs(Lighting:GetChildren()) do watchEffect(item) end
                effectAdded=Lighting.ChildAdded:Connect(function(item)
                    if state.wormPartyProtectionActive then watchEffect(item) end
                end)
                local camera=workspace.CurrentCamera
                if camera then camera.FieldOfView=targetFov(camera) end
                RunService:BindToRenderStep("LucidPartyBefore",Enum.RenderPriority.Camera.Value+2,function()
                    local current=workspace.CurrentCamera
                    beforeParty=state.wormPartyProtectionActive and current and {current,current.CFrame} or nil
                end)
                RunService:BindToRenderStep("LucidPartyAfter",Enum.RenderPriority.Camera.Value+4,function()
                    local saved=beforeParty; beforeParty=nil
                    if not state.wormPartyProtectionActive or not saved or workspace.CurrentCamera~=saved[1] then return end
                    local current=saved[1]
                    local delta=saved[2]:ToObjectSpace(current.CFrame)
                    local axis,angle=delta:ToAxisAngle()
                    -- Preserve unrelated translation and yaw/pitch changes;
                    -- undo only the known small local-Z Party rotation.
                    if delta.Position.Magnitude<0.00001 and (math.abs(angle)<0.00001
                        or (math.abs(axis.Z)>0.9999 and math.abs(angle)<=math.rad(15))) then
                        current.CFrame=saved[2]
                    end
                    local fov=targetFov(current)
                    if current.FieldOfView~=fov then current.FieldOfView=fov end
                end)
            end
            observeCamera()
            local cameraChanged=workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(observeCamera)
            createToggle("Remove Party Mode Effects",nextOrder(),false,function(on)
                state.wormPartyProtection=on; updateParty(); updateStatus()
            end)
            return updateParty,function()
                state.wormPartyProtection=false; stopParty()
                if cameraFovConnection then cameraFovConnection:Disconnect() end
                cameraChanged:Disconnect()
            end
        end
        local updateParty,cleanupParty=initializePartyProtection()
        local function watchLighting(object,targets)
            if lightingRecords[object] then return end
            if state.releaseBrightEffect then state.releaseBrightEffect(object) end
            local original={}
            lightingRecords[object]={original=original,targets=targets}
            for property,value in pairs(targets) do
                original[property]=object[property]
                table.insert(lightingConnections,object:GetPropertyChangedSignal(property):Connect(function()
                    if disposed or writingLighting or not state.wormEventLightingActive or not object.Parent then return end
                    if object[property]~=value then
                        original[property]=object[property]
                        writingLighting=true; object[property]=value; writingLighting=false
                    end
                end))
                if object[property]~=value then
                    writingLighting=true; object[property]=value; writingLighting=false
                end
            end
            if state.refreshBrightEffect then state.refreshBrightEffect(object) end
        end
        local function watchEventEffect(item)
            if item:IsA("Atmosphere") then
                local values=table.clone(normalAtmosphere); values.Density=0; values.Haze=0; values.Glare=0
                if cleanLightingMode then values.Offset=0 end
                watchLighting(item,values)
            elseif item:IsA("ColorCorrectionEffect") and (item.Name=="EventCC" or cleanLightingMode) then
                watchLighting(item,{Brightness=0,Contrast=0,Saturation=0,TintColor=Color3.new(1,1,1)})
            elseif item:IsA("SunRaysEffect") and item.Name=="SunRays" then
                watchLighting(item,cleanLightingMode and {Enabled=false,Intensity=0} or {Enabled=normalSunRays})
            elseif cleanLightingMode then
                if item:IsA("BloomEffect") or item:IsA("SunRaysEffect") then
                    watchLighting(item,{Enabled=false,Intensity=0})
                elseif item:IsA("BlurEffect") then
                    watchLighting(item,{Enabled=false,Size=0})
                elseif item:IsA("DepthOfFieldEffect") then
                    watchLighting(item,{Enabled=false,FarIntensity=0,NearIntensity=0})
                end
            end
        end
        state.getWormLightingOriginal=function(object,property)
            local record=lightingRecords[object]
            if record and record.original[property]~=nil then return record.original[property] end
            return object[property]
        end
        state.ownsWormLightingProperty=function(object,property)
            local record=lightingRecords[object]
            return record~=nil and record.targets[property]~=nil
        end
        local function stopLighting(useNormal)
            for _,connection in ipairs(lightingConnections) do connection:Disconnect() end
            table.clear(lightingConnections)
            state.wormEventLightingActive=false
            for object,record in pairs(lightingRecords) do
                if object.Parent then
                    local values=table.clone(record.original)
                    if useNormal then
                        if object==Lighting then
                            for property,value in pairs(normalLighting) do values[property]=value end
                        elseif object:IsA("Atmosphere") then values=table.clone(normalAtmosphere)
                            if state.removeFogEnabled then values.Density=0; values.Haze=0 end
                        elseif object:IsA("ColorCorrectionEffect") and object.Name=="EventCC" then values=record.targets
                        elseif object:IsA("SunRaysEffect") and object.Name=="SunRays" then values.Enabled=normalSunRays end
                    end
                    for property,value in pairs(values) do pcall(function() object[property]=value end) end
                end
            end
            table.clear(lightingRecords)
            cleanLightingMode=false
            if not disposed and state.refreshBrightEffects then state.refreshBrightEffects() end
        end
        local function updateLighting()
            local eventUsesLighting=eventName=="LightsOut" or eventName=="Mist" or eventName=="Earthquake"
            local wanted=(state.wormAlwaysEventLightingEnabled or state.wormCleanLightingEnabled
                or (state.wormEventLightingEnabled and eventUsesLighting)) and not disposed
            if wanted and state.wormEventLightingActive and cleanLightingMode~=(state.wormCleanLightingEnabled==true) then
                stopLighting(false)
            end
            if wanted and not state.wormEventLightingActive then
                cleanLightingMode=state.wormCleanLightingEnabled==true
                state.wormEventLightingActive=true
                local values=table.clone(normalLighting)
                if cleanLightingMode then values.ExposureCompensation=0; values.FogStart=100000; values.FogEnd=100000 end
                watchLighting(Lighting,values)
                for _,item in ipairs(Lighting:GetChildren()) do watchEventEffect(item) end
                table.insert(lightingConnections,Lighting.ChildAdded:Connect(function(item)
                    if state.wormEventLightingActive then watchEventEffect(item) end
                end))
            elseif not wanted and state.wormEventLightingActive then
                stopLighting(not eventUsesLighting)
            end
        end
        local function restoreQuake()
            if quakeTable then pcall(function() quakeTable.ShakeAmplitude=quakeOriginal end) end
            quakeTable=nil; quakeOriginal=nil; beforeQuake=nil
            if quakeFallback then
                RunService:UnbindFromRenderStep("LucidEarthquakeBefore")
                RunService:UnbindFromRenderStep("LucidEarthquakeAfter")
                quakeFallback=false
            end
        end
        local function updateQuake()
            local wanted=not disposed and eventName=="Earthquake" and (state.wormEarthquakeProtection or state.noCameraShake)
            if not wanted then restoreQuake(); return end
            local earthquake=config and config.Earthquake
            if quakeTable and quakeTable~=earthquake then restoreQuake() end
            if type(earthquake)=="table" and type(earthquake.ShakeAmplitude)=="number" then
                if not quakeTable then
                    local original=earthquake.ShakeAmplitude
                    if pcall(function() earthquake.ShakeAmplitude=0 end) then quakeTable=earthquake; quakeOriginal=original end
                elseif earthquake.ShakeAmplitude~=0 then
                    if not pcall(function() earthquake.ShakeAmplitude=0 end) then restoreQuake() end
                end
            end
            if quakeTable and quakeFallback then
                RunService:UnbindFromRenderStep("LucidEarthquakeBefore")
                RunService:UnbindFromRenderStep("LucidEarthquakeAfter"); quakeFallback=false
            elseif not quakeTable and not quakeFallback then
                -- Frozen/unavailable EventConfig: isolate the known +2 camera
                -- translation without unbinding the game's sound/lighting code.
                quakeFallback=true
                RunService:BindToRenderStep("LucidEarthquakeBefore",Enum.RenderPriority.Camera.Value+1,function()
                    local camera=workspace.CurrentCamera
                    beforeQuake=not state.freecamEnabled and camera and camera.CameraType~=Enum.CameraType.Scriptable
                        and {camera,camera.CFrame} or nil
                end)
                RunService:BindToRenderStep("LucidEarthquakeAfter",Enum.RenderPriority.Camera.Value+3,function()
                    local saved=beforeQuake; beforeQuake=nil
                    if not saved or workspace.CurrentCamera~=saved[1] then return end
                    local delta=saved[2]:ToObjectSpace(saved[1].CFrame)
                    local _,angle=delta:ToAxisAngle()
                    if math.abs(angle)<0.00001 and math.abs(delta.Position.Z)<0.00001 and delta.Position.Magnitude<10 then
                        saved[1].CFrame=saved[2]
                    end
                end)
            end
        end
        local function restoreBounce()
            bounceGeneration+=1
            if bounceConnection then bounceConnection:Disconnect(); bounceConnection=nil end
            if jumpConnection then jumpConnection:Disconnect(); jumpConnection=nil end
            for _,connection in ipairs(mutedBounce) do pcall(function() connection:Enable() end) end
            table.clear(mutedBounce); bounceHumanoid=nil; bounceRoot=nil; lastBounceScan=-math.huge
        end
        local function watchBounceCharacter(character)
            if character==bounceCharacter then return end
            for _,connection in ipairs(bounceChildConnections) do connection:Disconnect() end
            table.clear(bounceChildConnections); bounceCharacter=character
            if not character then return end
            local function changed(item)
                if item:IsA("Humanoid") or item.Name=="HumanoidRootPart" then
                    task.defer(function() if not disposed then reconcile() end end)
                end
            end
            table.insert(bounceChildConnections,character.ChildAdded:Connect(changed))
            table.insert(bounceChildConnections,character.ChildRemoved:Connect(changed))
        end
        local function muteBounceHandler(humanoid,root)
            if os.clock()-lastBounceScan<0.5 then return end
            lastBounceScan=os.clock()
            local readUpvalues=(debug and debug.getupvalues) or getupvalues
            if type(getconnections)~="function" or type(readUpvalues)~="function" or not config or not config.BouncyFloors then return end
            local ok,items=pcall(getconnections,humanoid.StateChanged)
            if not ok or type(items)~="table" then return end
            for _,connection in ipairs(items) do
                pcall(function()
                    if connection.Enabled~=true or type(connection.Function)~="function" then return end
                    local values=readUpvalues(connection.Function)
                    local hasConfig,hasHumanoid,hasRoot=false,false,false
                    for _,value in pairs(values) do
                        if value==config.BouncyFloors then hasConfig=true end
                        if value==humanoid then hasHumanoid=true end
                        if value==root then hasRoot=true end
                    end
                    -- All three exact identities must match EventClient's
                    -- bounce closure. Never disable unrelated movement hooks.
                    if hasConfig and hasHumanoid and hasRoot then
                        connection:Disable(); table.insert(mutedBounce,connection)
                    end
                end)
            end
        end
        local function updateBounce()
            local character=LocalPlayer.Character
            local active=not disposed and state.wormBounceProtection and eventName=="BouncyFloors"
            watchBounceCharacter(active and character or nil)
            local humanoid=character and character:FindFirstChildOfClass("Humanoid")
            local root=character and character:FindFirstChild("HumanoidRootPart")
            local wanted=active and humanoid and root
            if not wanted then restoreBounce(); return end
            if bounceHumanoid~=humanoid or bounceRoot~=root then
                restoreBounce(); bounceHumanoid=humanoid; bounceRoot=root; jumpRequestedAt=-math.huge
                local generation=bounceGeneration
                jumpConnection=UserInputService.JumpRequest:Connect(function() jumpRequestedAt=os.clock() end)
                bounceConnection=humanoid.StateChanged:Connect(function(_,newState)
                    if newState~=Enum.HumanoidStateType.Landed then return end
                    muteBounceHandler(humanoid,root)
                    updateStatus()
                    -- If selective connection inspection is unsupported, only
                    -- undo a matching post-landing bounce, never global velocity.
                    -- Also catches a callback already queued before it was muted.
                    task.defer(function()
                        if disposed or generation~=bounceGeneration or eventName~="BouncyFloors" or not state.wormBounceProtection
                            or LocalPlayer.Character~=character or not root.Parent or humanoid.Health<=0 then return end
                        local torso=character:FindFirstChild("Torso") or character:FindFirstChild("UpperTorso")
                        local carpetFlying=torso and torso:FindFirstChild("FlightHold") and torso:FindFirstChild("FlightPower")
                        if carpetFlying or state.flyEnabled or state.loopGotoEnabled or state.airWalkEnabled or root.Anchored
                            or humanoid.Sit or humanoid.PlatformStand or humanoid.Jump or os.clock()-jumpRequestedAt<0.25 then return end
                        local bounce=config and config.BouncyFloors
                        local minimum=bounce and tonumber(bounce.BounceForceMin) or 25
                        local maximum=bounce and tonumber(bounce.BounceForceMax) or 80
                        local velocity=root.AssemblyLinearVelocity
                        if humanoid:GetState()==Enum.HumanoidStateType.Jumping and velocity.Y>=minimum-0.1 and velocity.Y<=maximum+0.1 then
                            root.AssemblyLinearVelocity=Vector3.new(velocity.X,0,velocity.Z)
                            humanoid:ChangeState(Enum.HumanoidStateType.Running)
                        end
                    end)
                end)
            end
            muteBounceHandler(humanoid,root)
        end
        reconcile=function()
            if disposed then return end
            loadConfig(); updateLighting(); updateQuake(); updateBounce(); updateParty(); updateStatus()
        end
        state.refreshWormEventProtection=reconcile
        local function scheduleReconcile()
            task.defer(function() if not disposed then reconcile() end end)
        end
        local function bindRemote()
            local found=replicated:FindFirstChild("EventRemote")
            if found==remote then return end
            if remoteConnection then remoteConnection:Disconnect(); remoteConnection=nil end
            remote=found and found:IsA("RemoteEvent") and found or nil
            if remote then remoteConnection=remote.OnClientEvent:Connect(function(action,name)
                if action=="Start" and type(name)=="string" then eventName=name; scheduleReconcile()
                elseif action=="End" then eventName=nil; scheduleReconcile() end
            end) end
        end
        createToggle("Normal Event Lighting",nextOrder(),false,function(on)
            state.wormEventLightingEnabled=on; reconcile()
        end)
        createToggle("Counter Bouncy Floors",nextOrder(),false,function(on)
            state.wormBounceProtection=on; reconcile()
        end)
        createToggle("Remove Earthquake Shake",nextOrder(),false,function(on)
            state.wormEarthquakeProtection=on; reconcile()
        end)
        create("TextLabel",{Size=UDim2.new(1,0,0,44),BackgroundTransparency=1,TextWrapped=true,
            Text="Party: steady zoom / no roll or tint. Lighting: Lights Out / Mist / quake.\nAlways-on look: Lighting > Lights Out Look (Always).",
            TextColor3=Color3.fromRGB(160,150,185),TextSize=10,Font=Enum.Font.Gotham,LayoutOrder=nextOrder(),Parent=currentSection})
        track(workspace:GetAttributeChangedSignal("ActiveEvent"):Connect(function()
            eventName=workspace:GetAttribute("ActiveEvent")
            if eventName=="" then eventName=nil end
            scheduleReconcile()
        end))
        track(replicated.ChildAdded:Connect(function(item)
            if item.Name=="EventRemote" then bindRemote()
            elseif item.Name=="EventConfig" then scheduleReconcile() end
        end))
        track(replicated.ChildRemoved:Connect(function(item)
            if item==configModule then restoreQuake(); configModule=nil; config=nil; scheduleReconcile()
            elseif item==remote then bindRemote() end
        end))
        track(LocalPlayer.CharacterAdded:Connect(scheduleReconcile))
        track(LocalPlayer.CharacterRemoving:Connect(function() restoreBounce(); watchBounceCharacter(nil) end))
        bindRemote(); reconcile()
        addCleanup(function()
            disposed=true; state.wormEventLightingEnabled=false; state.wormCleanLightingEnabled=false
            state.wormAlwaysEventLightingEnabled=false
            state.wormBounceProtection=false; state.wormEarthquakeProtection=false
            if remoteConnection then remoteConnection:Disconnect() end
            stopLighting(eventName~= "LightsOut" and eventName~="Mist" and eventName~="Earthquake")
            cleanupParty(); restoreQuake(); restoreBounce(); watchBounceCharacter(nil)
            state.refreshWormEventProtection=nil; state.getWormLightingOriginal=nil; state.ownsWormLightingProperty=nil
        end)
    end
    initializeEventProtections()
    end
    do
    local function initializeBatMacro()
        -- Combined normal tool actions, adapted from the tested standalone.
        -- One owned worker: never force Enabled, edit Config, call hit remotes,
        -- alter hitboxes, or create independent racing click/reequip loops.
        sectionLabel("Bat Automation",nextOrder())
        state.wormBatCycleInterval=0.01
        state.wormBatMacroEnabled=false
        local intervalRow=rowFrame(nextOrder(),30)
        create("TextLabel",{Size=UDim2.new(1,-80,1,0),BackgroundTransparency=1,
            Text="Cycle interval (0.001–1 s)",TextColor3=Color3.fromRGB(220,210,235),
            TextSize=11,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,Parent=intervalRow})
        local intervalBox=styledBox(intervalRow,{Size=UDim2.new(0,74,0,25),
            Position=UDim2.new(1,-74,0.5,-12),Text="0.01"})
        local disposed=false
        local run=nil
        local setter=nil
        local synchronizing=false
        local status=nil
        local function refreshInterval()
            local value=tonumber(state.wormBatCycleInterval)
            if not value or value~=value or math.abs(value)==math.huge then value=0.01 end
            state.wormBatCycleInterval=math.clamp(value,0.001,1)
            if not disposed and intervalBox.Parent then intervalBox.Text=string.format("%.3g",state.wormBatCycleInterval) end
        end
        intervalBox.FocusLost:Connect(function()
            state.wormBatCycleInterval=tonumber(intervalBox.Text) or state.wormBatCycleInterval
            refreshInterval()
        end)
        local function show(text)
            if not disposed and status and status.Parent and status.Text~=text then status.Text=text end
        end
        local function otherTool(current)
            for _,item in ipairs(current.character:GetChildren()) do
                if item:IsA("Tool") and item~=current.bat then return true end
            end
            return false
        end
        local function stop(reason,restore)
            local current=run
            run=nil; state.wormBatMacroEnabled=false -- Invalidate sleepers before tool events.
            if current then
                for _,connection in ipairs(current.connections) do connection:Disconnect() end
                table.clear(current.connections)
                if LocalPlayer.Character==current.character and current.humanoid.Parent==current.character then
                    if current.bat.Parent==current.character then pcall(function() current.bat:Deactivate() end) end
                    if restore~=false and current.humanoid.Health>0 and current.bat.Parent==current.backpack and not otherTool(current) then
                        pcall(function() current.humanoid:EquipTool(current.bat) end)
                    end
                end
            end
            if setter and not disposed then
                synchronizing=true; setter(false,true); synchronizing=false
            end
            show(reason or "Off — equip your Bat, then enable.")
        end
        local function valid(current)
            if disposed or run~=current or not screenGui.Parent then return false end
            if LocalPlayer.Character~=current.character or not current.character.Parent
                or current.humanoid.Parent~=current.character or current.humanoid.Health<=0 then
                stop("Stopped — character unavailable/dead.",false); return false
            end
            if LocalPlayer:FindFirstChildOfClass("Backpack")~=current.backpack
                or (current.bat.Parent~=current.character and current.bat.Parent~=current.backpack) then
                stop("Stopped — Bat/backpack unavailable.",false); return false
            end
            if otherTool(current) then stop("Stopped — another tool selected.",false); return false end
            return true
        end
        local function start()
            if disposed or run then return end
            refreshInterval()
            local character=LocalPlayer.Character
            local humanoid=character and character:FindFirstChildOfClass("Humanoid")
            local backpack=LocalPlayer:FindFirstChildOfClass("Backpack")
            if not humanoid or humanoid.Health<=0 or not backpack then
                stop("Wait for your living character and Backpack.",false); return
            end
            local bat=nil
            for _,item in ipairs(character:GetChildren()) do
                if item:IsA("Tool") then
                    if bat or item.Name:lower()~="bat" then stop("Equip only your Bat first.",false); return end
                    bat=item
                end
            end
            if not bat then stop("Equip your Bat first, then enable.",false); return end
            -- Shut down a previous standalone macro so it cannot race this worker.
            if type(sharedEnvironment.__LUCID_BAT_REEQUIP_STOP)=="function" then
                pcall(sharedEnvironment.__LUCID_BAT_REEQUIP_STOP)
            end
            local current={character=character,humanoid=humanoid,backpack=backpack,bat=bat,
                attempts=0,skips=0,connections={},nextStatus=0}
            run=current; state.wormBatMacroEnabled=true
            table.insert(current.connections,humanoid.Died:Connect(function()
                if run==current then stop("Stopped — character died.",false) end
            end))
            table.insert(current.connections,bat.Destroying:Connect(function()
                if run==current then stop("Stopped — Bat removed.",false) end
            end))
            show("Running — clicks + re-equips together. Escape stops.")
            task.spawn(function()
                local ok,message=pcall(function()
                    while valid(current) do
                        if bat.Parent~=character then stop("Stopped — Bat manually unequipped.",false); return end
                        local period=state.wormBatCycleInterval -- Commit edits at the next complete cycle.
                        if bat.Enabled then
                            local now=os.clock()
                            current.firstAttemptAt=current.firstAttemptAt or now
                            current.lastAttemptAt=now; current.attempts+=1
                            bat:Activate()
                        else
                            current.skips+=1 -- Respect game-disabled tools; do not force cooldown off.
                        end
                        if not valid(current) then return end
                        if os.clock()>=current.nextStatus then
                            current.nextStatus=os.clock()+0.25
                            local gap=current.attempts>1 and string.format("%.3fs",(current.lastAttemptAt-current.firstAttemptAt)/(current.attempts-1)) or "waiting"
                            show(string.format("Attempts %d | Disabled skips %d\nActual mean cycle: %s — not confirmed hits",current.attempts,current.skips,gap))
                        end
                        task.wait(period/2)
                        if not valid(current) then return end
                        if bat.Parent~=character then stop("Stopped — Bat manually unequipped.",false); return end
                        bat:Deactivate()
                        if not valid(current) then return end
                        humanoid:UnequipTools()
                        if not valid(current) then return end
                        if bat.Parent~=backpack then stop("Stopped — unequip did not complete.",false); return end
                        task.wait(period/2)
                        if not valid(current) then return end
                        humanoid:EquipTool(bat)
                        if not valid(current) then return end
                        if bat.Parent~=character then stop("Stopped — equip did not complete.",false); return end
                    end
                end)
                if not ok and run==current then
                    stop("Stopped — tool action failed.")
                    warn("[Lucid Bat Macro] "..tostring(message))
                end
            end)
        end
        local _,_,setToggle=createToggle("Bat Click + Re-equip",nextOrder(),false,function(on)
            if synchronizing then return end
            if on then start() else stop("Off — equip your Bat, then enable.") end
        end)
        setter=setToggle
        local statusRow=rowFrame(nextOrder(),34)
        status=create("TextLabel",{Size=UDim2.new(1,0,1,0),BackgroundTransparency=1,
            Text="Off — equip your Bat, then enable.",TextWrapped=true,
            TextColor3=Color3.fromRGB(170,155,200),TextSize=10,Font=Enum.Font.Gotham,
            TextXAlignment=Enum.TextXAlignment.Left,Parent=statusRow})
        create("TextLabel",{Size=UDim2.new(1,0,0,34),BackgroundTransparency=1,
            Text="Runs until off. Escape stops. No extender required.\nFrame-limited timing; cooldown and hitboxes stay unchanged.",
            TextWrapped=true,TextColor3=Color3.fromRGB(145,180,155),TextSize=10,Font=Enum.Font.Gotham,
            LayoutOrder=nextOrder(),Parent=currentSection})
        track(LocalPlayer.CharacterRemoving:Connect(function() if run then stop("Stopped — character removed.",false) end end))
        track(LocalPlayer.CharacterAdded:Connect(function() if run then stop("Stopped — character replaced.",false) end end))
        track(UserInputService.WindowFocusReleased:Connect(function() if run then stop("Stopped — window focus lost.") end end))
        track(UserInputService.InputBegan:Connect(function(input)
            if run and input.KeyCode==Enum.KeyCode.Escape then stop("Stopped with Escape.") end
        end))
        state.wormBatMacroApi={stop=stop,refreshInterval=refreshInterval}
        addCleanup(function()
            disposed=true; stop("Unloaded")
            state.wormBatMacroApi=nil
        end)
    end
    initializeBatMacro()
    end
    sectionLabel("Climb Scary Worm Tower 3",nextOrder())
    local removeBananaPeels=false
    local removeLandmines=false
    local removeAllObstacles=false
    local scaryWormEspEnabled=false
    local scaryWormHighlights=setmetatable({},{__mode="k"})
    local hazardEspEnabled={banana=false,mine=false}
    local hazardHighlights=setmetatable({},{__mode="k"})
    local hazardGhosts={}
    local preserveHazardGhost=function() end

    -- TowerCase walls are hidden locally so either toggle can be reversed.
    -- The position and dimensions distinguish this Level1Main from the other
    -- parts with the same name elsewhere in the tower.
    local removeLevelOneMain=false
    local removeEveryTowerMain=false
    local hiddenTowerMains={}
    local towerMainConnection=nil
    local towerMainRoots=setmetatable({},{__mode="k"})
    local towerMainPollGeneration=0
    local towerMainScanQueued=false
    local wallPositions={Vector3.new(-192,142.5,-204.802),Vector3.new(-148.5,142.5,-166.618)}
    local wallSizes={Vector3.new(13.631,135,86),Vector3.new(90,135,1)}
    local protectedFloorPosition=Vector3.new(-192,75.5,-166.118)
    local protectedFloorSize=Vector3.new(89,1,86)
    local protectedLevelFivePosition=Vector3.new(-242,739.5,-116.645)
    local protectedLevelFiveSize=Vector3.new(20,1,18)
    -- Exact local-removal whitelist: {position XYZ, size XYZ}.
    -- Name + ReleaseReady child folder are checked before these dimensions.
    local releaseReadyTargets={
        X1={Level2Main={
            {-225.5,218.5,-166.618,90,17,25},{-157,312,-148.618,32,66,18},
            {-193,312,-127.118,11,66,90},{-158.5,218.5,-166.618,90,17,21},
            {-191,218.5,-204.118,15,17,44},{-191,218.5,-128.618,14,17,44},
            {-214,312,-148.618,32,66,48},{-193,312,-188.118,47,66,90},
        }},
        Template={Level3Main={
            {-223.5,412.5,-166.618,29,135,90},{-183,412.5,-197.618,52,135,28},
            {-152.5,412.5,-166.618,9,135,90},{-183,398,-122.118,52,106,1},
            {-195,455.5,-122.118,28,9,1},{-183,470,-122.118,52,20,1},
            {-165.5,455.5,-122.118,17,9,1},
        }},
        ZigZags={
            Level4Main={{-193,547.5,-166.618,90,135,90}},
            Level8Main={{-193,1092.5,-166.654,90,135,90}},
        },
        DoubleInverse={Level5Main={
            {-237.5,673,-166.654,1,116,90},{-193,685,-211.154,88,140,1},
            {-148.5,617.5,-159.654,1,5,6},{-148.5,685,-139.154,1,140,35},
            {-148.5,692,-159.654,1,126,6},{-148.5,685,-187.154,1,140,49},
            {-193,685,-122.154,88,140,1},{-237.5,743,-195.654,1,24,32},
            {-237.5,743,-147.654,1,24,52},{-237.5,747,-176.654,1,16,6},
        }},
        Logs={Level6Main={{-193,822.5,-166.654,90,135,90}}},
        PSliced={Level7Main={{-193,957.5,-166.654,90,135,90}}},
    }
    local sekretPassTargets={
        {-173.5,455,-129.118,13,10,1},{-181.5,455,-129.118,13,10,1},
        {-169,455,-135.118,1,10,8},{-177.5,460.5,-128.618,12,1,9},
        {-173.5,461,-135.118,1,2,17},{-186,456,-135.118,1,12,8},
        {-189.5,456,-146.618,22,12,1},{-177.5,467.956055,-146.617798,24,11.912,25},
        {-165.5,456,-146.618,22,12,1},{-177.5,456,-158.118,1,12,25},
    }
    local sekretPassLevelOneToThreeTargets={
        {-172.5,81.5,-136.118,27,11,1},{-177.5,87.5,-131.618,18,1,11},
        {-182.5,81.5,-136.118,27,11,1},{-177.5,81.5,-150.118,1,11,11},
        {-172.5,269,-145.118,9,364,1},{-177.5,269.5,-140.118,1,363,11},
        {-182.5,269,-145.118,9,364,1},{-177.5,269,-150.118,1,364,11},
    }
    local protectedSekretPasses={
        {-177.5,450.5,-137.618,4,1,23},{-186,450.5,-148.618,18,1,6},
        {-169,450.5,-148.618,18,1,6},{-177.5,450.5,-154.118,7,1,11},
    }
    local function matchesPartSpec(part,specs)
        local position,size=part.Position,part.Size
        for _,spec in ipairs(specs) do
            if math.abs(position.X-spec[1])<=0.5 and math.abs(position.Y-spec[2])<=0.5
                and math.abs(position.Z-spec[3])<=0.5 and math.abs(size.X-spec[4])<=0.5
                and math.abs(size.Y-spec[5])<=0.5 and math.abs(size.Z-spec[6])<=0.5 then
                return true
            end
        end
        return false
    end
    local function inTowerCase(part)
        local parent=part.Parent
        while parent and parent~=workspace do
            if parent.Name=="TowerCase" then return true end
            parent=parent.Parent
        end
        return false
    end
    local function isTowerMain(part)
        return part:IsA("BasePart") and part.Name:lower():match("main$")~=nil and inTowerCase(part)
    end
    local function isSekretPass(part)
        if not part:IsA("BasePart") then return false end
        local parent=part.Parent
        local inSekretLevel=false
        while parent and parent~=workspace do
            if parent.Name=="SekretLevel" then inSekretLevel=true; break end
            parent=parent.Parent
        end
        if not inSekretLevel or matchesPartSpec(part,protectedSekretPasses) then return false end
        return (part.Name=="LevelSekretPass" and matchesPartSpec(part,sekretPassTargets))
            or matchesPartSpec(part,sekretPassLevelOneToThreeTargets)
    end
    local function isReleaseReadyTarget(part)
        if not part:IsA("BasePart") then return false end
        local section=part.Parent
        local releaseReady=section and section.Parent
        if not (section and releaseReady and releaseReady.Name=="ReleaseReady"
            and releaseReady:IsDescendantOf(workspace)) then return false end
        local sectionTargets=releaseReadyTargets[section.Name]
        local partTargets=sectionTargets and sectionTargets[part.Name]
        return partTargets~=nil and matchesPartSpec(part,partTargets)
    end
    local function isSelectedLevelOneMain(part)
        if not isTowerMain(part) or part.Name~="Level1Main" then return false end
        for index,position in ipairs(wallPositions) do
            if (part.Position-position).Magnitude<2 and (part.Size-wallSizes[index]).Magnitude<2 then
                return true
            end
        end
        return false
    end
    local function isProtectedTowerFloor(part)
        return isTowerMain(part) and part.Name=="Level1Main"
            and (part.Position-protectedFloorPosition).Magnitude<2
            and (part.Size-protectedFloorSize).Magnitude<2
    end
    local function isProtectedLevelFive(part)
        local section=part.Parent
        local releaseReady=section and section.Parent
        return part.Name=="Level5Main" and part:IsA("UnionOperation")
            and section~=nil and section.Name=="DoubleInverse"
            and releaseReady~=nil and releaseReady.Name=="ReleaseReady"
            and releaseReady:IsDescendantOf(workspace)
            and (part.Position-protectedLevelFivePosition).Magnitude<2
            and (part.Size-protectedLevelFiveSize).Magnitude<2
    end
    local function shouldHideTowerMain(part)
        if isProtectedTowerFloor(part) or isProtectedLevelFive(part) then return false end
        return (removeEveryTowerMain and (isTowerMain(part) or isSekretPass(part)
            or isReleaseReadyTarget(part) or ((part:IsA("Seat") or part:IsA("VehicleSeat"))
                and part:FindFirstAncestor("KarKerKar_Tries")~=nil)))
            or (removeLevelOneMain and isSelectedLevelOneMain(part))
    end
    local function refreshTowerMain(part)
        if not part or not part:IsA("BasePart") then return end
        local saved=hiddenTowerMains[part]
        if part.Parent and shouldHideTowerMain(part) then
            if not saved then
                saved={transparency=part.Transparency,canCollide=part.CanCollide,
                    canTouch=part.CanTouch,canQuery=part.CanQuery}
                if part:IsA("Seat") or part:IsA("VehicleSeat") then saved.disabled=part.Disabled end
                hiddenTowerMains[part]=saved
            end
            part.Transparency=1
            part.CanCollide=false
            part.CanTouch=false
            part.CanQuery=false
            if saved.disabled~=nil then part.Disabled=true end
        elseif saved then
            if part.Parent then
                part.Transparency=saved.transparency
                part.CanCollide=saved.canCollide
                part.CanTouch=saved.canTouch
                part.CanQuery=saved.canQuery
                if saved.disabled~=nil then part.Disabled=saved.disabled end
            end
            hiddenTowerMains[part]=nil
        end
    end
    local function scanTowerMains()
        for _,part in ipairs(workspace:GetDescendants()) do
            if part.Name=="TowerCase" or part.Name=="SekretLevel" or part.Name=="ReleaseReady"
                or (part.Name=="KarKerKar_Tries" and part:IsA("Model")) then
                towerMainRoots[part]=true
            end
            if isTowerMain(part) or isSekretPass(part) or isReleaseReadyTarget(part)
                or ((part:IsA("Seat") or part:IsA("VehicleSeat"))
                    and part:FindFirstAncestor("KarKerKar_Tries")) then
                refreshTowerMain(part)
            end
        end
        for part in pairs(hiddenTowerMains) do refreshTowerMain(part) end
    end
    local function scanLoadedTowerRoots()
        for root in pairs(towerMainRoots) do
            if not root:IsDescendantOf(workspace) then
                towerMainRoots[root]=nil
            else
                for _,part in ipairs(root:GetDescendants()) do
                    if part:IsA("BasePart") and (isTowerMain(part) or isSekretPass(part)
                        or isReleaseReadyTarget(part) or ((part:IsA("Seat") or part:IsA("VehicleSeat"))
                            and part:FindFirstAncestor("KarKerKar_Tries"))) then
                        refreshTowerMain(part)
                    end
                end
            end
        end
        for part in pairs(hiddenTowerMains) do refreshTowerMain(part) end
    end
    local function queueTowerMainScan()
        if towerMainScanQueued then return end
        towerMainScanQueued=true
        task.delay(0.1,function()
            towerMainScanQueued=false
            if removeLevelOneMain or removeEveryTowerMain then scanTowerMains() end
        end)
    end
    local function updateTowerMainMonitor()
        if removeLevelOneMain or removeEveryTowerMain then
            if not towerMainConnection then
                towerMainConnection=workspace.DescendantAdded:Connect(function(object)
                    if object.Name=="TowerCase" or object.Name=="SekretLevel"
                        or object.Name=="ReleaseReady" or object.Name=="DS1"
                        or object.Name=="KarKerKar_Tries"
                        or releaseReadyTargets[object.Name] then
                        queueTowerMainScan()
                    elseif object:IsA("BasePart") and (object.Name:lower():match("main$")
                        or object.Name=="LevelSekretPass"
                        or matchesPartSpec(object,sekretPassLevelOneToThreeTargets)
                        or ((object:IsA("Seat") or object:IsA("VehicleSeat"))
                            and object:FindFirstAncestor("KarKerKar_Tries"))) then
                        task.defer(refreshTowerMain,object)
                    end
                end)
                towerMainPollGeneration+=1
                local generation=towerMainPollGeneration
                task.spawn(function()
                    while generation==towerMainPollGeneration and screenGui.Parent do
                        task.wait(2)
                        if generation==towerMainPollGeneration and (removeLevelOneMain or removeEveryTowerMain) then
                            scanLoadedTowerRoots()
                        end
                    end
                end)
            end
            queueTowerMainScan()
        else
            towerMainPollGeneration+=1
            if towerMainConnection then towerMainConnection:Disconnect(); towerMainConnection=nil end
            for part in pairs(hiddenTowerMains) do refreshTowerMain(part) end
            table.clear(towerMainRoots)
        end
    end
    createToggle("Remove Level 1 Main Walls",nextOrder(),false,function(on)
        removeLevelOneMain=on
        updateTowerMainMonitor()
    end)
    createToggle("Remove All Tower Mains",nextOrder(),false,function(on)
        removeEveryTowerMain=on
        updateTowerMainMonitor()
    end)
    addCleanup(function()
        removeLevelOneMain=false; removeEveryTowerMain=false
        updateTowerMainMonitor()
    end)

    local function isInsideObstacles(object)
        local obstacles=workspace:FindFirstChild("Obstacles")
        return obstacles and object~=obstacles and object:IsDescendantOf(obstacles)
    end
    local function shouldRemoveObstacle(object)
        if removeAllObstacles and isInsideObstacles(object) then return true end
        local lowerName=object.Name:lower()
        if removeBananaPeels and lowerName:find("banana peel",1,true) then
            -- Equipped tools live under a player's Character, which is itself
            -- inside workspace. Preserve that tool so it can still activate;
            -- only remove the deployed peel after it leaves the character.
            local tool=object:IsA("Tool") and object or object:FindFirstAncestorOfClass("Tool")
            local holder=tool and tool.Parent
            if holder and Players:GetPlayerFromCharacter(holder) then return false end
            local character=object:FindFirstAncestorOfClass("Model")
            if character and Players:GetPlayerFromCharacter(character) then return false end
            return true
        end
        if removeLandmines and (lowerName:find("landmine",1,true) or lowerName:find("land mine",1,true)) then return true end
        return false
    end
    local function removeMatchingObstacle(object)
        if object and object.Parent and shouldRemoveObstacle(object) then
            if hazardEspEnabled.cylinderEsp then
                hazardEspEnabled.cylinderEsp.capture(object)
                for _,descendant in ipairs(object:GetDescendants()) do hazardEspEnabled.cylinderEsp.capture(descendant) end
            end
            preserveHazardGhost(object)
            pcall(function() object:Destroy() end)
        end
    end
    local function sweepObstacles()
        for _,object in ipairs(workspace:GetDescendants()) do removeMatchingObstacle(object) end
    end
    local function heldByPlayer(object)
        local tool=object:IsA("Tool") and object or object:FindFirstAncestorOfClass("Tool")
        if tool and tool.Parent and Players:GetPlayerFromCharacter(tool.Parent) then return true end
        local character=object:FindFirstAncestorOfClass("Model")
        return character and Players:GetPlayerFromCharacter(character)~=nil
    end
    local function hazardKind(object)
        if heldByPlayer(object) then return nil end
        local name=object.Name:lower()
        if name:find("banana peel",1,true) then return "banana" end
        if name:find("landmine",1,true) or name:find("land mine",1,true) then return "mine" end
        return nil
    end
    local function hazardTransform(object)
        if object:IsA("BasePart") then return object.CFrame,object.Size end
        if object:IsA("Model") then
            local ok,cframe,size=pcall(object.GetBoundingBox,object)
            if ok then return cframe,size end
        end
        return nil,nil
    end
    local function clearHazardGhosts()
        for key,marker in pairs(hazardGhosts) do
            if marker and marker.Parent then marker:Destroy() end
            hazardGhosts[key]=nil
        end
    end
    preserveHazardGhost=function(object)
        local kind=hazardKind(object)
        if not kind or not hazardEspEnabled[kind] then return end
        local cframe,size=hazardTransform(object)
        if not cframe then return end
        local position=cframe.Position
        local key=string.format("%s:%d:%d:%d",kind,math.floor(position.X/2+0.5),math.floor(position.Y/2+0.5),math.floor(position.Z/2+0.5))
        if hazardGhosts[key] and hazardGhosts[key].Parent then return end
        local marker=Instance.new("Part")
        marker.Name="LucidHazardGhost"; marker.Anchored=true; marker.CanCollide=false; marker.CanTouch=false; marker.CanQuery=false
        marker.Transparency=1; marker.Size=Vector3.new(math.max(1,size.X),math.max(0.5,size.Y),math.max(1,size.Z)); marker.CFrame=cframe
        marker.Parent=workspace
        local box=Instance.new("BoxHandleAdornment")
        box.Name="GhostOutline"; box.Adornee=marker; box.AlwaysOnTop=true; box.ZIndex=10; box.Size=marker.Size
        box.Color3=kind=="banana" and Color3.fromRGB(255,220,35) or Color3.fromRGB(255,75,35)
        box.Transparency=0.35; box.Parent=marker
        local tag=Instance.new("BillboardGui")
        tag.Name="GhostLabel"; tag.Adornee=marker; tag.AlwaysOnTop=true; tag.Size=UDim2.new(0,110,0,24); tag.StudsOffset=Vector3.new(0,marker.Size.Y/2+0.8,0); tag.Parent=marker
        local label=Instance.new("TextLabel")
        label.Size=UDim2.fromScale(1,1); label.BackgroundTransparency=1; label.Text=kind=="banana" and "Banana (removed)" or "Mine (removed)"
        label.TextColor3=box.Color3; label.TextStrokeTransparency=0.25; label.Font=Enum.Font.GothamBold; label.TextSize=12; label.Parent=tag
        hazardGhosts[key]=marker
    end
    local function addHazardHighlight(object)
        local kind=hazardKind(object)
        if not kind or not hazardEspEnabled[kind] or hazardHighlights[object] or not (object:IsA("Model") or object:IsA("BasePart")) then return end
        local highlight=Instance.new("Highlight")
        highlight.Name="LucidHazardESP_"..kind; highlight.Adornee=object
        highlight.FillColor=kind=="banana" and Color3.fromRGB(255,220,35) or Color3.fromRGB(255,75,35)
        highlight.OutlineColor=kind=="banana" and Color3.fromRGB(255,245,110) or Color3.fromRGB(255,155,70)
        highlight.FillTransparency=0.82; highlight.OutlineTransparency=0.1
        highlight.DepthMode=Enum.HighlightDepthMode.AlwaysOnTop; highlight.Parent=object
        hazardHighlights[object]=highlight
    end
    hazardEspEnabled.cylinderEsp=(function()
        local markers={}
        local positions={}
        -- Fixed XYZ from the user's 38-line tower mine collector report.
        -- The pasted report contained the same 38 entries twice.
        local fixedPositions={
            {-227.119644,103.221207,-222.469299},
            {-241.490219,166.221207,-204.492813},
            {-143.969864,207.221207,-194.379761},
            {-167.337265,213.221207,-223.582031},
            {-202.872208,219.221207,-217.653351},
            {-231.836670,224.221207,-216.521790},
            {-240.551819,225.221207,-208.475128},
            {-233.916336,227.221207,-202.193039},
            {-227.825134,227.221207,-200.837555},
            {-227.623291,227.221207,-204.276993},
            {-227.117004,227.221207,-189.680984},
            {-224.440750,227.221207,-201.162079},
            {-235.508484,231.221207,-164.341141},
            {-217.822113,237.221207,-133.356598},
            {-150.518219,510.221191,-213.177628},
            {-150.200760,510.221191,-216.445251},
            {-147.425903,510.221191,-213.550751},
            {-161.426346,512.221191,-215.931702},
            {-172.892609,514.221191,-223.468582},
            {-184.782150,516.221191,-215.426086},
            {-241.761658,528.221191,-195.497879},
            {-247.581070,537.221191,-139.292801},
            {-249.923798,540.221191,-111.663277},
            {-247.263275,540.221191,-113.893547},
            {-244.616852,540.221191,-116.111992},
            {-241.955078,540.221191,-118.343315},
            {-239.334183,540.221191,-120.540382},
            {-228.224960,541.221191,-113.661980},
            {-207.140274,545.221191,-115.727776},
            {-195.094284,547.221191,-111.652725},
            {-183.444748,549.221191,-115.327675},
            {-171.796356,551.221191,-112.724342},
            {-152.640564,554.221191,-115.284042},
            {-143.361603,560.221191,-154.226715},
            {-150.521713,570.221191,-213.278381},
            {-239.822083,591.221191,-174.486908},
            {-247.014572,598.221191,-132.589096},
            {-206.979111,605.221191,-110.558929},
        }
        local fixedSize=Vector3.new(2.719,0.442,2.719)
        for _,coordinates in ipairs(fixedPositions) do
            local position=Vector3.new(coordinates[1],coordinates[2],coordinates[3])
            local key=string.format("%.3f:%.3f:%.3f",position.X,position.Y,position.Z)
            positions[key]={position=position,size=fixedSize}
        end
        local folder=nil
        local function clear()
            if folder then folder:Destroy(); folder=nil end
            table.clear(markers)
        end
        local function show(position,size,key)
            if not hazardEspEnabled.mine or markers[key] then return end
            if not folder then
                folder=Instance.new("Folder")
                folder.Name="LucidMineCylinderESP"
                folder.Parent=workspace
            end
            local marker=Instance.new("Part")
            marker.Name="MineCylinderMarker"
            marker.Shape=Enum.PartType.Cylinder
            marker.Size=Vector3.new(size.Y,size.X,size.Z)
            marker.CFrame=CFrame.new(position)*CFrame.Angles(0,0,math.rad(90))
            marker.Anchored=true; marker.CanCollide=false; marker.CanTouch=false; marker.CanQuery=false
            marker.CastShadow=false; marker.Material=Enum.Material.Neon
            marker.Color=Color3.fromRGB(255,35,35); marker.Transparency=0.65
            marker.Parent=folder
            markers[key]=marker
        end
        local function capture(object)
            if not object:IsA("MeshPart") or not object:IsDescendantOf(workspace)
                or heldByPlayer(object) then return end
            if not string.find(tostring(object.MeshId),"14911033970",1,true) then return end
            local size=object.Size
            if math.abs(size.X-2.719)>0.1 or math.abs(size.Y-0.442)>0.1
                or math.abs(size.Z-2.719)>0.1 then return end
            local position=object.Position
            local key=string.format("%.3f:%.3f:%.3f",position.X,position.Y,position.Z)
            positions[key]={position=position,size=size}
            show(position,size,key)
        end
        local function showRemembered()
            for key,data in pairs(positions) do show(data.position,data.size,key) end
        end
        return {add=capture,capture=capture,showRemembered=showRemembered,clear=clear}
    end)()
    local function clearHazardHighlights(kind)
        for object,highlight in pairs(hazardHighlights) do
            if not kind or highlight.Name=="LucidHazardESP_"..kind then
                if highlight.Parent then highlight:Destroy() end; hazardHighlights[object]=nil
            end
        end
    end
    local function scanHazards()
        for _,object in ipairs(workspace:GetDescendants()) do
            addHazardHighlight(object)
            hazardEspEnabled.cylinderEsp.add(object)
        end
    end
    local function isScaryWorm(object)
        return object and object.Name:lower():find("scary worm",1,true)~=nil
    end
    local function addScaryWormHighlight(object)
        if not scaryWormEspEnabled or not object or not object.Parent or not isScaryWorm(object) then return end
        if scaryWormHighlights[object] and scaryWormHighlights[object].Parent then return end
        local target=(object:IsA("Model") or object:IsA("BasePart")) and object
            or object:FindFirstChildWhichIsA("Model",true) or object:FindFirstChildWhichIsA("BasePart",true)
        if not target then return end
        local highlight=Instance.new("Highlight")
        highlight.Name="LucidScaryWormESP"
        highlight.Adornee=target
        highlight.FillColor=Color3.fromRGB(255,35,35)
        highlight.FillTransparency=0.9
        highlight.OutlineColor=Color3.fromRGB(255,45,45)
        highlight.OutlineTransparency=0.35
        highlight.DepthMode=Enum.HighlightDepthMode.AlwaysOnTop
        highlight.Parent=object
        scaryWormHighlights[object]=highlight
    end
    local function clearScaryWormHighlights()
        for object,highlight in pairs(scaryWormHighlights) do
            if highlight and highlight.Parent then highlight:Destroy() end
            scaryWormHighlights[object]=nil
        end
        for _,highlight in ipairs(workspace:GetDescendants()) do
            if highlight:IsA("Highlight") and highlight.Name=="LucidScaryWormESP" then highlight:Destroy() end
        end
    end
    local function scanScaryWorms()
        for _,object in ipairs(workspace:GetDescendants()) do
            if isScaryWorm(object) then addScaryWormHighlight(object) end
        end
    end

    createToggle("Remove Banana Peels",nextOrder(),false,function(on)
        removeBananaPeels=on
        if on then task.defer(sweepObstacles) end
    end)
    createToggle("Remove Landmines",nextOrder(),false,function(on)
        removeLandmines=on
        if on then task.defer(sweepObstacles) end
    end)
    createToggle("Banana Peel ESP (Yellow)",nextOrder(),false,function(on)
        hazardEspEnabled.banana=on
        if on then task.defer(scanHazards) else clearHazardHighlights("banana") end
    end)
    createToggle("Landmine ESP (Red)",nextOrder(),false,function(on)
        hazardEspEnabled.mine=on
        if on then hazardEspEnabled.cylinderEsp.showRemembered(); task.defer(scanHazards)
        else clearHazardHighlights("mine"); hazardEspEnabled.cylinderEsp.clear() end
    end)
    actionButton("Clear Hazard Ghost ESP",function(button)
        clearHazardGhosts(); button.Text="Hazard ghosts cleared"
        task.delay(1.2,function() if button.Parent then button.Text="Clear Hazard Ghost ESP" end end)
    end,Color3.fromRGB(85,55,62))
    createToggle("Remove All Workspace Obstacles",nextOrder(),false,function(on)
        removeAllObstacles=on
        if on then task.defer(sweepObstacles) end
    end)
    createToggle("Scary Worm ESP (Red 90% Transparent)",nextOrder(),false,function(on)
        scaryWormEspEnabled=on
        if on then task.defer(scanScaryWorms) else clearScaryWormHighlights() end
    end)

    -- Remove KillParts: hybrid event + lightweight backup poll.
    -- ChildAdded catches newly created KillParts instantly. A yielded
    -- 0.1 s backup poll handles reparenting or edge cases the event misses.
    local removeKillPartsEnabled = false
    local killPartsConnection = nil
    local killPartsPollToken = nil -- unique token per toggle-on cycle

    local function destroyKillParts()
        local target = workspace:FindFirstChild("KillParts")
        if target then pcall(function() target:Destroy() end) end
    end

    local function startKillPartsMonitor()
        -- Destroy anything already present
        destroyKillParts()

        -- Event: catch KillParts the moment it is added to Workspace
        if killPartsConnection then killPartsConnection:Disconnect() end
        killPartsConnection = workspace.ChildAdded:Connect(function(child)
            if removeKillPartsEnabled and child.Name == "KillParts" then
                task.defer(function()
                    if child and child.Parent then pcall(function() child:Destroy() end) end
                end)
            end
        end)
        track(killPartsConnection)

        -- Lightweight backup poll: yields properly, exits when token changes
        local token = {}
        killPartsPollToken = token
        task.spawn(function()
            while killPartsPollToken == token and removeKillPartsEnabled and screenGui.Parent do
                destroyKillParts()
                task.wait(0.1)
            end
        end)
    end

    local function stopKillPartsMonitor()
        killPartsPollToken = nil -- invalidate running poll
        if killPartsConnection then
            killPartsConnection:Disconnect()
            killPartsConnection = nil
        end
    end

    createToggle("Remove KillParts",nextOrder(),false,function(on)
        removeKillPartsEnabled = on
        if on then
            startKillPartsMonitor()
        else
            stopKillPartsMonitor()
        end
    end)

    track(workspace.DescendantAdded:Connect(function(object)
        hazardEspEnabled.cylinderEsp.capture(object)
        if removeBananaPeels or removeLandmines or removeAllObstacles then
            task.defer(removeMatchingObstacle,object)
        end
        if hazardEspEnabled.banana or hazardEspEnabled.mine then task.defer(addHazardHighlight,object) end
        if hazardEspEnabled.mine then
            task.defer(hazardEspEnabled.cylinderEsp.add,object)
            task.delay(0.5,hazardEspEnabled.cylinderEsp.add,object)
        end
        if scaryWormEspEnabled and isScaryWorm(object) then task.defer(addScaryWormHighlight,object) end
    end))
    addCleanup(function()
        scaryWormEspEnabled=false; hazardEspEnabled.banana=false; hazardEspEnabled.mine=false
        clearScaryWormHighlights(); clearHazardHighlights(); clearHazardGhosts(); hazardEspEnabled.cylinderEsp.clear()
        removeKillPartsEnabled=false; stopKillPartsMonitor()
    end)
    for _,object in ipairs(workspace:GetDescendants()) do hazardEspEnabled.cylinderEsp.capture(object) end
end

-- General, event-driven kill-part inspector. Detection is heuristic because
-- client scripts cannot inspect server-only damage code.
do
    useCategory("World")
    sectionLabel("Kill Part Inspector",nextOrder())
    local inspectorWindow=nil
    local inspectorOpen=false
    local inspectorPinned=false
    local inspectorMinimized=false
    local inspectorConnection=nil
    local inspectorRemovingConnection=nil
    local inspectorCandidates={}
    local inspectorRemoved={}
    local inspectorSelected=nil
    local inspectorBroad=false
    local inspectorScanning=false
    local inspectorMarker=nil
    local refreshInspector=function() end

    local function inspectorCharacterPart(part)
        local ancestor=part and part.Parent
        while ancestor and ancestor~=workspace do
            if ancestor:IsA("Tool") or ancestor:FindFirstChildOfClass("Humanoid") then return true end
            ancestor=ancestor.Parent
        end
        return false
    end
    local function inspectorPath(object)
        local ok,value=pcall(function() return object:GetFullName() end)
        return ok and value or tostring(object and object.Name or "Unknown")
    end
    local function inspectorReason(part)
        if not part or not part:IsA("BasePart") or inspectorCharacterPart(part) then return nil end
        local ancestor=part
        while ancestor and ancestor~=workspace do
            local normalized=ancestor.Name:lower():gsub("[%s_%-]","")
            for _,word in ipairs({"killpart","killbrick","killzone","deathpart","deathbrick","deathzone","lava","acid","spike","damagepart","hurtbox"}) do
                if normalized:find(word,1,true) then return "Name/ancestor: "..ancestor.Name end
            end
            for key,value in pairs(ancestor:GetAttributes()) do
                local lower=key:lower()
                if (lower:find("damage",1,true) or lower:find("lethal",1,true) or lower:find("kill",1,true))
                    and (value==true or (type(value)=="number" and value>0)) then
                    return "Attribute: "..key.."="..tostring(value)
                end
            end
            ancestor=ancestor.Parent
        end
        if inspectorBroad and part:FindFirstChildOfClass("TouchTransmitter") then
            return "Touch trigger (low confidence)"
        end
    end
    local function inspectKillPartCandidate(object)
        if object and object:IsA("TouchTransmitter") then object=object.Parent end
        if not object or not object:IsA("BasePart") or inspectorRemoved[object] then return end
        local reason=inspectorReason(object)
        if reason then inspectorCandidates[object]={reason=reason,path=inspectorPath(object)}
        else inspectorCandidates[object]=nil end
    end
    local function scanKillPartCandidates()
        if inspectorScanning then return end
        inspectorScanning=true
        task.spawn(function()
            for index,object in ipairs(workspace:GetDescendants()) do
                if not inspectorOpen or not screenGui.Parent then break end
                inspectKillPartCandidate(object)
                if index%250==0 then refreshInspector(); task.wait() end
            end
            inspectorScanning=false; refreshInspector()
        end)
    end
    local function restoreInspectorPart(part)
        local record=inspectorRemoved[part]
        if not record then return true end
        local ok=pcall(function()
            if not record.parent or not record.parent:IsDescendantOf(game) then error("Original parent unavailable") end
            part.Parent=record.parent
        end)
        if ok then inspectorRemoved[part]=nil; inspectKillPartCandidate(part) end
        return ok
    end
    local function stopInspectorWatch()
        if inspectorConnection then inspectorConnection:Disconnect(); inspectorConnection=nil end
        if inspectorRemovingConnection then inspectorRemovingConnection:Disconnect(); inspectorRemovingConnection=nil end
    end
    local function startInspectorWatch()
        stopInspectorWatch()
        inspectorConnection=workspace.DescendantAdded:Connect(function(object)
            if inspectorOpen then task.defer(function() inspectKillPartCandidate(object); refreshInspector() end) end
        end)
        inspectorRemovingConnection=workspace.DescendantRemoving:Connect(function(object)
            if inspectorOpen and inspectorCandidates[object] and not inspectorRemoved[object] then
                inspectorCandidates[object]=nil; task.defer(refreshInspector)
            end
        end)
        scanKillPartCandidates()
    end
    local function buildInspectorWindow()
        if inspectorWindow then return end
        local window=create("Frame",{Name="LucidKillPartInspector",Size=UDim2.new(0,500,0,470),
            Position=UDim2.new(0.5,-250,0.5,-235),BackgroundColor3=Color3.fromRGB(24,23,30),
            BackgroundTransparency=0.08,BorderSizePixel=0,Active=true,Draggable=true,Visible=false,Parent=screenGui})
        inspectorWindow=window
        create("UICorner",{CornerRadius=UDim.new(0,9),Parent=window})
        create("UIStroke",{Color=Color3.fromRGB(120,85,180),Thickness=1.2,Parent=window})
        create("TextLabel",{Size=UDim2.new(1,-108,0,34),Position=UDim2.new(0,10,0,0),BackgroundTransparency=1,
            Text="Kill Part Inspector",TextColor3=Color3.fromRGB(235,225,245),TextSize=13,Font=Enum.Font.GothamBold,
            TextXAlignment=Enum.TextXAlignment.Left,Parent=window})
        local pin=create("TextButton",{Size=UDim2.new(0,28,0,26),Position=UDim2.new(1,-96,0,4),
            BackgroundColor3=Color3.fromRGB(62,55,82),BorderSizePixel=0,Text="Pin",TextColor3=Color3.new(1,1,1),
            TextSize=9,Font=Enum.Font.GothamSemibold,Parent=window})
        local minimize=create("TextButton",{Size=UDim2.new(0,28,0,26),Position=UDim2.new(1,-64,0,4),
            BackgroundColor3=Color3.fromRGB(48,44,62),BorderSizePixel=0,Text="-",TextColor3=Color3.new(1,1,1),
            TextSize=13,Font=Enum.Font.GothamBold,Parent=window})
        local close=create("TextButton",{Size=UDim2.new(0,28,0,26),Position=UDim2.new(1,-32,0,4),
            BackgroundColor3=Color3.fromRGB(110,48,62),BorderSizePixel=0,Text="X",TextColor3=Color3.new(1,1,1),
            TextSize=11,Font=Enum.Font.GothamBold,Parent=window})
        for _,button in ipairs({pin,minimize,close}) do create("UICorner",{CornerRadius=UDim.new(0,5),Parent=button}) end
        local content=create("Frame",{Size=UDim2.new(1,-16,1,-42),Position=UDim2.new(0,8,0,36),BackgroundTransparency=1,Parent=window})
        local status=create("TextLabel",{Size=UDim2.new(1,0,0,20),BackgroundTransparency=1,Text="Ready",
            TextColor3=Color3.fromRGB(175,165,195),TextSize=10,Font=Enum.Font.Gotham,
            TextXAlignment=Enum.TextXAlignment.Left,Parent=content})
        local search=styledBox(content,{Size=UDim2.new(1,0,0,26),Position=UDim2.new(0,0,0,23),Text="",
            PlaceholderText="Filter by path or reason...",ClearTextOnFocus=false})
        local list=create("ScrollingFrame",{Size=UDim2.new(1,0,0,250),Position=UDim2.new(0,0,0,54),
            CanvasSize=UDim2.new(),AutomaticCanvasSize=Enum.AutomaticSize.Y,BackgroundColor3=Color3.fromRGB(18,18,24),
            BackgroundTransparency=0.2,BorderSizePixel=0,ScrollBarThickness=3,Parent=content})
        create("UICorner",{CornerRadius=UDim.new(0,6),Parent=list})
        create("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,3),Parent=list})
        local detail=create("TextLabel",{Size=UDim2.new(1,0,0,48),Position=UDim2.new(0,0,0,309),BackgroundTransparency=1,
            Text="Select a suspect to mark it in the map.",TextColor3=Color3.fromRGB(205,195,220),TextSize=10,
            Font=Enum.Font.Gotham,TextWrapped=true,TextXAlignment=Enum.TextXAlignment.Left,
            TextYAlignment=Enum.TextYAlignment.Top,Parent=content})
        local marker=Instance.new("SelectionBox")
        marker.Name="LucidKillPartMarker"; marker.LineThickness=0.06; marker.Color3=Color3.fromRGB(255,90,65)
        marker.SurfaceTransparency=0.82; marker.Parent=workspace.CurrentCamera or workspace
        inspectorMarker=marker
        local function compactButton(text,x,width,callback,color)
            local button=create("TextButton",{Size=UDim2.new(0,width,0,25),Position=UDim2.new(0,x,0,361),
                BackgroundColor3=color or Color3.fromRGB(58,48,77),BorderSizePixel=0,Text=text,
                TextColor3=Color3.new(1,1,1),TextSize=10,Font=Enum.Font.GothamSemibold,Parent=content})
            create("UICorner",{CornerRadius=UDim.new(0,5),Parent=button}); button.MouseButton1Click:Connect(callback); return button
        end
        local touchButton
        compactButton("Rescan",0,62,function() scanKillPartCandidates() end)
        touchButton=compactButton("Touch: OFF",66,78,function()
            inspectorBroad=not inspectorBroad; touchButton.Text="Touch: "..(inspectorBroad and "ON" or "OFF")
            table.clear(inspectorCandidates); scanKillPartCandidates()
        end)
        compactButton("Remove",148,70,function()
            local part=inspectorSelected
            if not part or inspectorRemoved[part] or not part:IsDescendantOf(workspace) then return end
            local record={parent=part.Parent}
            local ok=pcall(function() part.Parent=nil end)
            if ok then inspectorRemoved[part]=record; marker.Adornee=nil; detail.Text="Removed locally: "..inspectorPath(part) end
            refreshInspector()
        end,Color3.fromRGB(120,48,58))
        compactButton("Restore",222,70,function()
            if inspectorSelected then
                detail.Text=restoreInspectorPart(inspectorSelected) and "Restored locally." or "Original parent is unavailable."
                refreshInspector()
            end
        end,Color3.fromRGB(48,105,72))
        compactButton("Restore All",296,86,function()
            local failed=0
            for part in pairs(inspectorRemoved) do if not restoreInspectorPart(part) then failed+=1 end end
            detail.Text=failed==0 and "All removed parts restored locally." or (failed.." parts could not be restored.")
            refreshInspector()
        end)
        compactButton("Copy",386,52,function()
            local lines={"Lucid Kill Part Inspector | Place "..game.PlaceId,"Suspects are heuristic."}
            for part,record in pairs(inspectorCandidates) do
                if part:IsDescendantOf(workspace) or inspectorRemoved[part] then table.insert(lines,record.path.." | "..record.reason) end
            end
            table.sort(lines)
            if setclipboard then setclipboard(table.concat(lines,"\n")); detail.Text="Report copied."
            else print(table.concat(lines,"\n")); detail.Text="Clipboard unavailable; report printed." end
        end)
        create("TextLabel",{Size=UDim2.new(1,0,0,26),Position=UDim2.new(0,0,0,394),BackgroundTransparency=1,
            Text="Orange marker = selected suspect. Touch mode includes harmless triggers.",TextColor3=Color3.fromRGB(150,140,170),
            TextSize=9,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,Parent=content})
        refreshInspector=function()
            if not list.Parent then return end
            for _,child in ipairs(list:GetChildren()) do if child:IsA("GuiObject") then child:Destroy() end end
            local entries={}; local query=search.Text:lower()
            for part,record in pairs(inspectorCandidates) do
                if not inspectorRemoved[part] and not part:IsDescendantOf(workspace) then inspectorCandidates[part]=nil
                elseif (record.path.." "..record.reason):lower():find(query,1,true) then table.insert(entries,{part=part,record=record}) end
            end
            table.sort(entries,function(a,b) return a.record.path:lower()<b.record.path:lower() end)
            local shown=math.min(#entries,300)
            status.Text=string.format("%d suspects%s • %s",#entries,#entries>shown and (" • showing first "..shown) or "",
                inspectorScanning and "scanning" or "watching new parts")
            for index=1,shown do
                local entry=entries[index]
                local row=create("TextButton",{Size=UDim2.new(1,-4,0,25),BackgroundColor3=Color3.fromRGB(38,34,50),
                    BorderSizePixel=0,Text=entry.record.path,TextColor3=Color3.fromRGB(225,215,235),TextSize=10,
                    Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd,
                    LayoutOrder=index,Parent=list})
                create("UICorner",{CornerRadius=UDim.new(0,4),Parent=row})
                create("UIPadding",{PaddingLeft=UDim.new(0,6),Parent=row})
                row.MouseButton1Click:Connect(function()
                    inspectorSelected=entry.part; marker.Adornee=entry.part:IsDescendantOf(workspace) and entry.part or nil
                    detail.Text=entry.record.path.."\n"..entry.record.reason
                end)
            end
        end
        search:GetPropertyChangedSignal("Text"):Connect(refreshInspector)
        pin.MouseButton1Click:Connect(function() inspectorPinned=not inspectorPinned; pin.Text=inspectorPinned and "ON" or "Pin" end)
        local layout
        local function setMinimized(value)
            if inspectorMinimized==value then return end
            if value then layout.expandedHeight=window.Size.Y.Offset end
            inspectorMinimized=value
            content.Visible=not value
            window.Size=UDim2.fromOffset(window.Size.X.Offset,value and 36 or layout.expandedHeight)
            minimize.Text=value and "+" or "-"
        end
        minimize.MouseButton1Click:Connect(function() setMinimized(not inspectorMinimized) end)
        close.MouseButton1Click:Connect(function()
            inspectorOpen=false; window.Visible=false; marker.Adornee=nil; stopInspectorWatch()
        end)
        layout=registerDetachableWindow(window,function() return inspectorPinned end,function() return inspectorOpen end,
            function(value) inspectorPinned=value==true; pin.Text=inspectorPinned and "ON" or "Pin" end,
            function(value)
                inspectorOpen=value==true; window.Visible=inspectorOpen
                if inspectorOpen then startInspectorWatch() else marker.Adornee=nil; stopInspectorWatch() end
            end,function() return inspectorMinimized end,setMinimized)
    end
    state.prepareSavedInspector=function(windows)
        if type(windows)=="table" and type(windows.LucidKillPartInspector)=="table" then buildInspectorWindow() end
    end
    actionButton("Open Kill Part Inspector",function(button)
        buildInspectorWindow(); inspectorOpen=true; inspectorWindow.Visible=true; startInspectorWatch()
        button.Text="Inspector opened"; task.delay(1,function() if button.Parent then button.Text="Open Kill Part Inspector" end end)
    end,Color3.fromRGB(75,52,105))
    addCleanup(function()
        inspectorOpen=false; stopInspectorWatch()
        for part in pairs(inspectorRemoved) do restoreInspectorPart(part) end
        if inspectorMarker and inspectorMarker.Parent then inspectorMarker:Destroy() end
        if inspectorWindow and inspectorWindow.Parent then inspectorWindow:Destroy() end
    end)

    -- Keep the game-specific platform and door controls in their own scope;
    -- the surrounding toolkit is close to Luau's local-register limit.
    task.defer(function()
        if not screenGui.Parent then return end
        useCategory("Scary Worm Tower 3")
        sectionLabel("Level 3 Platform",nextOrder())

        local platformName="LucidLevel3SquarePlatformTest"
        local ownedPlatform=nil
        local function removeTowerPlatform()
            if ownedPlatform and ownedPlatform.Parent then ownedPlatform:Destroy() end
            ownedPlatform=nil
        end
        local function createTowerPlatform()
            removeTowerPlatform()
            local existing=workspace:FindFirstChild(platformName)
            if existing and existing:GetAttribute("LucidPlatformTest") then existing:Destroy() end
            local model=Instance.new("Model")
            model.Name=platformName
            model:SetAttribute("LucidPlatformTest",true)
            local function addSection(name,minX,maxX,minZ,maxZ)
                local part=Instance.new("Part")
                part.Name=name; part.Anchored=true; part.CanCollide=true
                part.Size=Vector3.new(maxX-minX,1,maxZ-minZ)
                part.CFrame=CFrame.new((minX+maxX)/2,464.5,(minZ+maxZ)/2)
                part.Material=Enum.Material.Concrete
                part.Color=Color3.fromRGB(135,139,132)
                part.Transparency=0.5
                part.Parent=model
            end
            -- Six-point test shape, with a half-stud overlap at the join.
            addSection("WideLowerSection",-234.85,-190.10,-208.13,-156.53)
            addSection("NarrowUpperSection",-234.85,-216.21,-157.61,-108.71)
            model.Parent=workspace
            ownedPlatform=model
        end
        createToggle("Level 3 Thin Platform",nextOrder(),false,function(on)
            if on then createTowerPlatform() else removeTowerPlatform() end
        end)
        addCleanup(removeTowerPlatform)

        sectionLabel("Level 1 Platform",nextOrder())
        local level1Platform=nil
        local function removeLevel1Platform()
            if level1Platform then level1Platform:Destroy(); level1Platform=nil end
        end
        createToggle("Level 1 Area Platform",nextOrder(),false,function(on)
            removeLevel1Platform()
            if not on then return end
            local part=Instance.new("Part")
            part.Name="LucidLevel1AreaPlatform"
            part.Anchored=true; part.CanCollide=true; part.CanTouch=false
            part.Size=Vector3.new(627.84,1,517.79)
            part.CFrame=CFrame.new(-165.05,75.6,-143.085)
            part.Material=Enum.Material.Concrete
            part.Color=Color3.fromRGB(135,139,132)
            part.Transparency=0.5
            level1Platform=part
            part.Parent=workspace
        end)
        addCleanup(removeLevel1Platform)

        do
            local stairs
            local function removeStairs()
                if stairs then stairs:Destroy(); stairs=nil end
            end
            createToggle("Level 1 Stairs",nextOrder(),false,function(on)
                removeStairs()
                if not on then return end
                local bottomRight=Vector3.new(-46.67,78.81,-242.26)
                local bottomLeft=Vector3.new(-46.47,78.81,-233.05)
                local topRight=Vector3.new(-29.74,95.21,-242.96)
                local topLeft=Vector3.new(-28.66,95.21,-232.98)
                -- Copied coordinates are avatar-root positions. Match the bottom tread to the Level 1 platform surface.
                local surfaceOffset=bottomRight.Y-(75.6+0.5)
                local thickness=0.6
                local intervals=math.ceil((topRight.Y-bottomRight.Y)/1.1)
                stairs=Instance.new("Model")
                stairs.Name="LucidLevel1Stairs"
                for index=0,intervals do
                    local fraction=index/intervals
                    local right=bottomRight:Lerp(topRight,fraction)
                    local left=bottomLeft:Lerp(topLeft,fraction)
                    local span=right-left
                    local position=(right+left)/2-Vector3.new(0,surfaceOffset+thickness/2,0)
                    local step=Instance.new("Part")
                    step.Name="Step "..(index+1)
                    step.Size=Vector3.new(span.Magnitude,thickness,3)
                    step.CFrame=CFrame.fromMatrix(position,span.Unit,Vector3.yAxis)
                    step.Anchored=true
                    step.CanCollide=true
                    step.CanTouch=false
                    step.Material=Enum.Material.Concrete
                    step.Color=Color3.fromRGB(135,139,132)
                    step.Transparency=0.5
                    step.Parent=stairs
                end
                stairs.Parent=workspace
            end)
            addCleanup(removeStairs)
        end

        local doorDetectorCache={}
        local doorRetryAt={}
        local function clickTowerOpen(targetX,targetY,label,silent)
            local detector=doorDetectorCache[label]
            if not detector or not detector:IsDescendantOf(workspace) then
                doorDetectorCache[label]=nil
                if silent and os.clock()<(doorRetryAt[label] or 0) then return end
                local selected,score
                for _,item in ipairs(workspace:GetDescendants()) do
                    if item.Name=="Open" and item:IsA("BasePart") then
                        local dx=math.abs(item.Position.X-targetX)
                        local dy=math.abs(item.Position.Y-targetY)
                        if dx<2 and dy<2 and (not score or dx+dy<score) then
                            selected=item; score=dx+dy
                        end
                    end
                end
                detector=selected and selected:FindFirstChildWhichIsA("ClickDetector",true)
                if detector then
                    doorDetectorCache[label]=detector
                else
                    doorRetryAt[label]=os.clock()+5
                    if not silent then
                        notifyLucid(label,selected and "No ClickDetector found" or "Open part is not loaded/found",Color3.fromRGB(220,125,95))
                    end
                    return
                end
            end
            if type(fireclickdetector)~="function" then
                if not silent then notifyLucid(label,"Executor lacks fireclickdetector",Color3.fromRGB(220,125,95)) end
                return
            end
            local ok,err=pcall(fireclickdetector,detector)
            if not silent then
                if ok then
                    notifyLucid(label,"Click sent",Color3.fromRGB(75,210,120))
                else
                    notifyLucid(label,"Click failed: "..tostring(err),Color3.fromRGB(220,125,95))
                end
            end
        end
        sectionLabel("Tower Door Buttons",nextOrder())
        local detachDoorRow=rowFrame(nextOrder(),30)
        local detachDoorButton=create("TextButton",{Size=UDim2.new(1,0,0,26),
            BackgroundColor3=Color3.fromRGB(65,52,95),BorderSizePixel=0,
            Text="Detach Door Buttons",TextColor3=Color3.fromRGB(235,225,250),
            TextSize=11,Font=Enum.Font.GothamSemibold,Parent=detachDoorRow})
        create("UICorner",{CornerRadius=UDim.new(0,6),Parent=detachDoorButton})
        local doorAttachedHost=create("Frame",{Size=UDim2.new(1,0,0,0),
            AutomaticSize=Enum.AutomaticSize.Y,BackgroundTransparency=1,
            LayoutOrder=nextOrder(),Parent=currentSection})
        local doorTools=create("Frame",{Size=UDim2.new(1,0,0,0),
            AutomaticSize=Enum.AutomaticSize.Y,BackgroundTransparency=1,Parent=doorAttachedHost})
        create("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,
            Padding=UDim.new(0,6),Parent=doorTools})
        local doorCategory=currentSection
        currentSection=doorTools
        actionButton("Open Level 3 Door",function()
            clickTowerOpen(-180.928,454.5,"Level 3 Door")
        end)
        actionButton("Level 1 Open",function()
            clickTowerOpen(-173.103,80.518,"Level 1 Open")
        end)
        local minDoorInterval,maxDoorInterval=0.1,5
        state.towerDoorAutoInterval=math.clamp(tonumber(state.towerDoorAutoInterval) or 2.5,minDoorInterval,maxDoorInterval)
        local intervalRow=rowFrame(nextOrder(),30)
        create("TextLabel",{Size=UDim2.new(1,-83,1,0),BackgroundTransparency=1,
            Text=string.format("Auto-open interval (%.1f–%gs)",minDoorInterval,maxDoorInterval),TextColor3=Color3.fromRGB(220,210,235),
            TextSize=11,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,Parent=intervalRow})
        local intervalBox=styledBox(intervalRow,{Size=UDim2.new(0,74,0,25),
            Position=UDim2.new(1,-74,0.5,-12),Text=string.format("%.1f",state.towerDoorAutoInterval)})
        state.refreshTowerDoorIntervalBox=function()
            state.towerDoorAutoInterval=math.clamp(tonumber(state.towerDoorAutoInterval) or 2.5,minDoorInterval,maxDoorInterval)
            if intervalBox.Parent then intervalBox.Text=string.format("%.1f",state.towerDoorAutoInterval) end
        end
        intervalBox.FocusLost:Connect(function()
            local value=tonumber(intervalBox.Text)
            if value then state.towerDoorAutoInterval=value end
            state.refreshTowerDoorIntervalBox()
        end)
        local doorLoopTokens={level3=0,level1=0}
        local function setAutoDoor(key,on,x,y,label)
            doorLoopTokens[key]=doorLoopTokens[key]+1
            local token=doorLoopTokens[key]
            if not on then return end
            task.spawn(function()
                while screenGui.Parent and doorLoopTokens[key]==token do
                    clickTowerOpen(x,y,label,true)
                    task.wait(state.towerDoorAutoInterval)
                end
            end)
        end
        createToggle("Auto Open Level 3 Door",nextOrder(),false,function(on)
            setAutoDoor("level3",on,-180.928,454.5,"Level 3 Door")
        end)
        createToggle("Auto Level 1 Open",nextOrder(),false,function(on)
            setAutoDoor("level1",on,-173.103,80.518,"Level 1 Open")
        end)
        addCleanup(function()
            doorLoopTokens.level3=doorLoopTokens.level3+1
            doorLoopTokens.level1=doorLoopTokens.level1+1
        end)
        currentSection=doorCategory

        local doorWindow=create("Frame",{Name="LucidTowerDoorWindow",
            Size=UDim2.new(0,280,0,255),Position=UDim2.new(0.5,-140,0.5,-127),
            BackgroundColor3=Color3.fromRGB(24,22,34),BackgroundTransparency=0.12,
            BorderSizePixel=0,Active=true,Draggable=true,Visible=false,Parent=screenGui})
        create("UICorner",{CornerRadius=UDim.new(0,9),Parent=doorWindow})
        create("UIStroke",{Color=Color3.fromRGB(115,85,190),Thickness=1.3,Parent=doorWindow})
        create("TextLabel",{Size=UDim2.new(1,-124,0,30),Position=UDim2.fromOffset(10,3),
            BackgroundTransparency=1,Text="Tower Door Buttons",
            TextColor3=Color3.fromRGB(220,210,245),TextSize=13,
            Font=Enum.Font.GothamBold,TextXAlignment=Enum.TextXAlignment.Left,
            TextTruncate=Enum.TextTruncate.AtEnd,Parent=doorWindow})
        local doorPinButton=create("TextButton",{Size=UDim2.fromOffset(34,25),
            Position=UDim2.new(1,-111,0,4),BackgroundColor3=Color3.fromRGB(65,58,85),
            BorderSizePixel=0,Text="Pin",TextColor3=Color3.fromRGB(225,215,235),
            TextSize=9,Font=Enum.Font.GothamSemibold,Parent=doorWindow})
        local doorMinButton=create("TextButton",{Size=UDim2.fromOffset(30,25),
            Position=UDim2.new(1,-73,0,4),BackgroundColor3=Color3.fromRGB(65,58,85),
            BorderSizePixel=0,Text="-",TextColor3=Color3.fromRGB(225,215,235),
            TextSize=13,Font=Enum.Font.GothamBold,Parent=doorWindow})
        local doorAttachButton=create("TextButton",{Size=UDim2.fromOffset(30,25),
            Position=UDim2.new(1,-34,0,4),BackgroundColor3=Color3.fromRGB(105,65,75),
            BorderSizePixel=0,Text="X",TextColor3=Color3.new(1,1,1),
            TextSize=11,Font=Enum.Font.GothamBold,Parent=doorWindow})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=doorPinButton})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=doorMinButton})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=doorAttachButton})
        local doorWindowContent=create("ScrollingFrame",{Size=UDim2.new(1,-16,1,-58),
            Position=UDim2.fromOffset(8,36),BackgroundTransparency=1,BorderSizePixel=0,
            ScrollBarThickness=3,AutomaticCanvasSize=Enum.AutomaticSize.Y,
            ScrollingDirection=Enum.ScrollingDirection.Y,VerticalScrollBarInset=Enum.ScrollBarInset.Always,
            CanvasSize=UDim2.new(),Parent=doorWindow})
        local doorResizeHandle=makeResizableWindow(doorWindow,240,170)
        local doorMinimized=false
        local doorLayout
        local function setDoorMinimized(value)
            if doorMinimized==value then return end
            if value then doorLayout.expandedHeight=doorWindow.Size.Y.Offset end
            doorMinimized=value
            doorWindow.Size=UDim2.fromOffset(doorWindow.Size.X.Offset,value and 34 or doorLayout.expandedHeight)
            doorWindowContent.Visible=not value
            doorResizeHandle.Visible=not value
            doorMinButton.Text=value and "+" or "-"
        end
        doorMinButton.MouseButton1Click:Connect(function() setDoorMinimized(not doorMinimized) end)
        local doorDetached=false
        local doorPinned=false
        local function setDoorDetached(value)
            doorDetached=value==true
            doorTools.Parent=doorDetached and doorWindowContent or doorAttachedHost
            doorWindow.Visible=doorDetached
            detachDoorButton.Text=doorDetached and "Door Buttons Detached" or "Detach Door Buttons"
        end
        local function setDoorPinned(value)
            doorPinned=value==true
            doorPinButton.Text=doorPinned and "ON" or "Pin"
            doorPinButton.BackgroundColor3=doorPinned and Color3.fromRGB(150,115,45)
                or Color3.fromRGB(65,58,85)
        end
        detachDoorButton.MouseButton1Click:Connect(function() setDoorDetached(not doorDetached) end)
        doorAttachButton.MouseButton1Click:Connect(function() setDoorDetached(false) end)
        doorPinButton.MouseButton1Click:Connect(function() setDoorPinned(not doorPinned) end)
        doorLayout=registerDetachableWindow(doorWindow,function() return doorPinned end,
            function() return doorDetached end,setDoorPinned,setDoorDetached,
            function() return doorMinimized end,setDoorMinimized)
        addCleanup(function() if doorWindow.Parent then setDoorDetached(false) end end)
    end)

    task.defer(function()
        if not screenGui.Parent then return end
        useCategory("Scary Worm Tower 3")
        sectionLabel("Measured-Ping Server Finder",nextOrder())

        local filters={maxPing=170,minPlayers=10,maxPlayers=100,showUnmeasured=true}
        local candidates={}
        local selectedServer=nil
        local searchGeneration=0
        local historyView=false
        local sortByMeasured=true

        local function panelFilter(label,value)
            local row=rowFrame(nextOrder(),28)
            create("TextLabel",{Size=UDim2.new(0.6,0,1,0),BackgroundTransparency=1,
                Text=label,TextColor3=Color3.fromRGB(210,205,225),TextSize=11,
                Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,Parent=row})
            return styledBox(row,{Size=UDim2.new(0.4,0,0,24),Position=UDim2.new(0.6,0,0,2),
                Text=tostring(value),ClearTextOnFocus=false})
        end
        local panelPing=panelFilter("Max your ping (ms)",filters.maxPing)
        local panelMin=panelFilter("Minimum players",filters.minPlayers)
        local panelMax=panelFilter("Maximum players",filters.maxPlayers)
        local scanFromPanel=nil
        actionButton("Find Low-Ping Servers",function()
            if scanFromPanel then scanFromPanel() end
        end)
        local panelCurrent=create("TextLabel",{Size=UDim2.new(1,0,0,64),BackgroundTransparency=1,
            Text="Your ping: checking...",TextWrapped=true,TextColor3=Color3.fromRGB(175,205,220),
            TextSize=10,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,
            LayoutOrder=nextOrder(),Parent=currentSection})
        actionButton("Copy Ping Measurements",function(button)
            local ok=type(setclipboard)=="function" and pcall(setclipboard,state.latencyApi.report())
            button.Text=ok and "Ping report copied" or "Clipboard unavailable"
            task.delay(2,function() if button.Parent then button.Text="Copy Ping Measurements" end end)
        end)
        actionButton("Copy Game IDs",function(button)
            local ids="PlaceId: "..tostring(game.PlaceId).." | UniverseId: "..tostring(game.GameId)
            if setclipboard then pcall(setclipboard,ids) end
            button.Text="IDs shown in notification"
            notifyLucid("Game IDs",ids,Color3.fromRGB(55,215,235))
            task.delay(2,function() if button.Parent then button.Text="Copy Game IDs" end end)
        end)

        local panelStatus=create("TextLabel",{Size=UDim2.new(1,0,0,36),BackgroundTransparency=1,
            Text="Unvisited servers are unmeasured. Max ping filters recent personal measurements only.",TextWrapped=true,
            TextColor3=Color3.fromRGB(175,170,190),TextSize=10,Font=Enum.Font.Gotham,
            LayoutOrder=nextOrder(),Parent=currentSection})
        local panelResults=create("Frame",{Size=UDim2.new(1,0,0,215),BackgroundTransparency=1,
            LayoutOrder=nextOrder(),Parent=currentSection})
        create("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,2),Parent=panelResults})

        local browser=create("Frame",{Name="LucidServerBrowser",Size=UDim2.new(0,500,0,520),
            Position=UDim2.new(0.5,-250,0.5,-260),BackgroundColor3=Color3.fromRGB(24,22,34),
            BackgroundTransparency=0.08,BorderSizePixel=0,Active=true,Draggable=true,
            Visible=false,Parent=screenGui})
        create("UICorner",{CornerRadius=UDim.new(0,9),Parent=browser})
        create("UIStroke",{Color=Color3.fromRGB(115,85,190),Thickness=1.3,Parent=browser})
        makeResizableWindow(browser,360,320)
        create("TextLabel",{Size=UDim2.new(1,-42,0,28),Position=UDim2.fromOffset(10,5),
            BackgroundTransparency=1,Text="Lucid Server Browser",TextColor3=Color3.fromRGB(230,220,245),
            TextSize=14,Font=Enum.Font.GothamBold,TextXAlignment=Enum.TextXAlignment.Left,Parent=browser})
        local closeBrowser=create("TextButton",{Size=UDim2.fromOffset(26,24),
            Position=UDim2.new(1,-31,0,5),BackgroundColor3=Color3.fromRGB(90,55,65),
            BorderSizePixel=0,Text="X",TextColor3=Color3.new(1,1,1),TextSize=11,
            Font=Enum.Font.GothamBold,Parent=browser})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=closeBrowser})
        local currentPing=create("TextLabel",{Size=UDim2.new(1,-20,0,17),Position=UDim2.fromOffset(10,34),
            BackgroundTransparency=1,Text="Your ping: checking...",
            TextColor3=Color3.fromRGB(175,200,220),TextSize=10,Font=Enum.Font.Gotham,
            TextXAlignment=Enum.TextXAlignment.Left,Parent=browser})

        local publicHost=create("Frame",{Name="PublicServers",Size=UDim2.new(1,0,1,-32),
            Position=UDim2.fromOffset(0,32),BackgroundTransparency=1,Parent=browser})
        local function browserFilter(label,x,value)
            create("TextLabel",{Size=UDim2.new(0.3,0,0,16),Position=UDim2.new(x,8,0,54),
                BackgroundTransparency=1,Text=label,TextColor3=Color3.fromRGB(200,195,220),
                TextSize=10,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,Parent=publicHost})
            return styledBox(publicHost,{Size=UDim2.new(0.3,-4,0,24),Position=UDim2.new(x,8,0,72),
                Text=tostring(value),ClearTextOnFocus=false})
        end
        local browserPing=browserFilter("Max your ping",0,filters.maxPing)
        local browserMin=browserFilter("Min players",0.33,filters.minPlayers)
        local browserMax=browserFilter("Max players",0.66,filters.maxPlayers)
        local sortButton=create("TextButton",{Size=UDim2.new(0.5,-15,0,25),Position=UDim2.fromOffset(10,102),
            BackgroundColor3=Color3.fromRGB(60,52,85),BorderSizePixel=0,Text="Sort: Your measured first",
            TextColor3=Color3.new(1,1,1),TextSize=10,Font=Enum.Font.Gotham,Parent=publicHost})
        local unknownButton=create("TextButton",{Size=UDim2.new(0.5,-15,0,25),Position=UDim2.new(0.5,5,0,102),
            BackgroundColor3=Color3.fromRGB(60,52,85),BorderSizePixel=0,Text="Unmeasured: Show",
            TextColor3=Color3.new(1,1,1),TextSize=10,Font=Enum.Font.Gotham,Parent=publicHost})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=sortButton})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=unknownButton})
        local findBrowser=create("TextButton",{Size=UDim2.new(0.5,-15,0,25),Position=UDim2.fromOffset(10,132),
            BackgroundColor3=Color3.fromRGB(75,57,110),BorderSizePixel=0,Text="Find Servers",
            TextColor3=Color3.new(1,1,1),TextSize=11,Font=Enum.Font.GothamSemibold,Parent=publicHost})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=findBrowser})
        local visitedButton=create("TextButton",{Size=UDim2.new(0.5,-15,0,25),Position=UDim2.new(0.5,5,0,132),
            BackgroundColor3=Color3.fromRGB(60,80,85),BorderSizePixel=0,Text="Visited Measurements",
            TextColor3=Color3.new(1,1,1),TextSize=10,Font=Enum.Font.GothamSemibold,Parent=publicHost})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=visitedButton})
        local browserStatus=create("TextLabel",{Size=UDim2.new(1,-20,0,44),Position=UDim2.fromOffset(10,162),
            BackgroundTransparency=1,Text="Roblox list estimates are not your ping. Unvisited servers remain unmeasured.",TextWrapped=true,
            TextColor3=Color3.fromRGB(180,175,200),TextSize=10,Font=Enum.Font.Gotham,
            TextXAlignment=Enum.TextXAlignment.Left,Parent=publicHost})
        local browserResults=create("ScrollingFrame",{Size=UDim2.new(1,-20,1,-254),
            Position=UDim2.fromOffset(10,210),BackgroundTransparency=1,BorderSizePixel=0,
            ScrollBarThickness=4,AutomaticCanvasSize=Enum.AutomaticSize.Y,
            CanvasSize=UDim2.new(),Parent=publicHost})
        create("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,3),Parent=browserResults})
        local selectedLabel=create("TextLabel",{Size=UDim2.new(1,-175,0,34),Position=UDim2.new(0,10,1,-42),
            BackgroundTransparency=1,Text="Selected: none",TextColor3=Color3.fromRGB(205,200,225),
            TextSize=9,TextWrapped=true,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,Parent=publicHost})
        local joinBrowser=create("TextButton",{Size=UDim2.new(0,135,0,27),Position=UDim2.new(1,-160,1,-37),
            BackgroundColor3=Color3.fromRGB(62,110,78),BorderSizePixel=0,Text="Join Selected",
            TextColor3=Color3.new(1,1,1),TextSize=11,Font=Enum.Font.GothamSemibold,Parent=publicHost})
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=joinBrowser})

        -- Keep friend discovery/UI in its own scope; only fetch on demand.
        local function initializeFriendServers()
            local host=create("Frame",{Name="FriendServers",Size=UDim2.new(1,-20,1,-98),
                Position=UDim2.fromOffset(10,86),BackgroundTransparency=1,Visible=false,Parent=browser})
            local refresh=create("TextButton",{Size=UDim2.new(1,0,0,25),
                BackgroundColor3=Color3.fromRGB(75,57,110),BorderSizePixel=0,Text="Refresh Friends",
                TextColor3=Color3.new(1,1,1),TextSize=11,Font=Enum.Font.GothamSemibold,Parent=host})
            create("UICorner",{CornerRadius=UDim.new(0,5),Parent=refresh})
            local status=create("TextLabel",{Size=UDim2.new(1,0,0,34),Position=UDim2.fromOffset(0,29),
                BackgroundTransparency=1,Text="Friends playing this place. Presence refreshes about every 30s.",
                TextWrapped=true,TextColor3=Color3.fromRGB(180,175,200),TextSize=10,
                Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,Parent=host})
            local list=create("ScrollingFrame",{Size=UDim2.new(1,0,1,-117),Position=UDim2.fromOffset(0,66),
                BackgroundTransparency=1,BorderSizePixel=0,ScrollBarThickness=4,
                AutomaticCanvasSize=Enum.AutomaticSize.Y,CanvasSize=UDim2.new(),Parent=host})
            create("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,3),Parent=list})
            local selection=create("TextLabel",{Size=UDim2.new(1,0,0,17),Position=UDim2.new(0,0,1,-47),
                BackgroundTransparency=1,Text="Selected: none",TextColor3=Color3.fromRGB(205,200,225),
                TextSize=10,Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,
                TextTruncate=Enum.TextTruncate.AtEnd,Parent=host})
            local join=create("TextButton",{Size=UDim2.fromOffset(135,27),Position=UDim2.new(1,-135,1,-27),
                BackgroundColor3=Color3.fromRGB(62,110,78),BorderSizePixel=0,Text="Join Friend",
                TextColor3=Color3.new(1,1,1),TextSize=11,Font=Enum.Font.GothamSemibold,Parent=host})
            create("UICorner",{CornerRadius=UDim.new(0,5),Parent=join})
            local friends={}
            local selected=nil
            local busy=false
            local disposed=false
            local lastFetch=nil
            local hasLoaded=false
            local joinPending=false
            local function available(friend)
                return type(friend.id)=="string" and friend.id~=""
                    and friend.id~="00000000-0000-0000-0000-000000000000"
            end
            local function render()
                for _,item in ipairs(list:GetChildren()) do
                    if item:IsA("TextButton") then item:Destroy() end
                end
                selection.Text=selected and ("Selected: @"..selected.username) or "Selected: none"
                join.Text=selected and selected.id==game.JobId and "Already Here" or "Join Friend"
                for index,friend in ipairs(friends) do
                    local location=not available(friend) and "Server unavailable"
                        or (friend.id==game.JobId and "Already in this server" or "Join server")
                    local row=create("TextButton",{Size=UDim2.new(1,-5,0,38),
                        BackgroundColor3=friend==selected and Color3.fromRGB(62,105,80)
                            or Color3.fromRGB(47,43,59),BorderSizePixel=0,
                        Text=friend.displayName.." (@"..friend.username..")\n"..location,
                        TextColor3=Color3.fromRGB(230,225,240),TextSize=10,Font=Enum.Font.Gotham,
                        TextXAlignment=Enum.TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd,
                        LayoutOrder=index,Parent=list})
                    create("UICorner",{CornerRadius=UDim.new(0,4),Parent=row})
                    row.MouseButton1Click:Connect(function() selected=friend; render() end)
                end
            end
            local function refreshFriends()
                if disposed or busy then return end
                if lastFetch and os.clock()-lastFetch<30 then
                    status.Text="Roblox caches presence for 30s. Try again in "
                        ..math.ceil(30-(os.clock()-lastFetch)).."s."
                    return
                end
                busy=true; lastFetch=os.clock()
                selected=nil; friends={}; render()
                refresh.Text="Checking friends..."; status.Text="Finding friends playing this place..."
                task.spawn(function()
                    local ok,result=pcall(function() return LocalPlayer:GetFriendsOnlineAsync(200) end)
                    if disposed or not host.Parent or not screenGui.Parent then return end
                    busy=false; refresh.Text="Refresh Friends"
                    if not ok or type(result)~="table" then
                        lastFetch=nil
                        status.Text="Friends lookup failed. Try Refresh again."
                        warn("[Lucid Friends] Lookup failed: "..tostring(result))
                        return
                    end
                    local seen={}
                    for _,friend in pairs(result) do
                        if type(friend)=="table" and friend.IsOnline==true
                            and tonumber(friend.PlaceId)==game.PlaceId then
                            local userId=tonumber(friend.VisitorId)
                            if userId and userId~=LocalPlayer.UserId and not seen[userId] then
                                seen[userId]=true
                                local username=type(friend.UserName)=="string" and friend.UserName~=""
                                    and friend.UserName or tostring(userId)
                                table.insert(friends,{userId=userId,username=username,
                                    displayName=type(friend.DisplayName)=="string" and friend.DisplayName~=""
                                        and friend.DisplayName or username,
                                    id=friend.GameId}) -- Presence GameId is a server JobId, not a universe ID.
                            end
                        end
                    end
                    table.sort(friends,function(a,b)
                        if (a.id==game.JobId)~=(b.id==game.JobId) then return a.id==game.JobId end
                        return a.username:lower()<b.username:lower()
                    end)
                    hasLoaded=true; list.CanvasPosition=Vector2.zero; render()
                    status.Text=#friends>0 and (#friends.." friend(s) playing this place. Select one to join."
                        .." Presence may lag by 30s; server access still applies.")
                        or "No friends reported playing this place. Hidden locations cannot be listed."
                end)
            end
            refresh.MouseButton1Click:Connect(refreshFriends)
            join.MouseButton1Click:Connect(function()
                if busy or joinPending then return end
                if not selected then status.Text="Select a friend from the list first."; return end
                if not available(selected) then
                    status.Text="Roblox did not provide this friend's server. Joining is unavailable."; return
                end
                if selected.id==game.JobId then status.Text="You are already in this friend's server."; return end
                if not lastFetch or os.clock()-lastFetch>=30 then
                    refreshFriends()
                    status.Text="Refreshing an older list. Select your friend again when it finishes."; return
                end
                joinPending=true; join.Text="Joining..."
                status.Text="Joining @"..selected.username.."..."
                local ok,err=pcall(function()
                    TeleportService:TeleportToPlaceInstance(game.PlaceId,selected.id,LocalPlayer)
                end)
                if not ok and not disposed then
                    joinPending=false; join.Text="Join Friend"
                    status.Text="Join failed: "..tostring(err)
                end
            end)
            local failed=TeleportService.TeleportInitFailed:Connect(function(player,_,message)
                if player==LocalPlayer and joinPending and not disposed then
                    joinPending=false; join.Text="Join Friend"
                    status.Text="Join failed: "..tostring(message)..". Refresh to check their server."
                end
            end)
            addCleanup(function() disposed=true; failed:Disconnect() end)
            return function(visible)
                host.Visible=visible
                if visible and (not hasLoaded or not lastFetch or os.clock()-lastFetch>=30) then
                    refreshFriends()
                end
            end
        end
        local showFriends=initializeFriendServers()
        local function initializeUsernameSearch()
            local host=create("Frame",{Name="UsernameProfileSearch",Size=UDim2.new(1,-20,1,-98),
                Position=UDim2.fromOffset(10,86),BackgroundTransparency=1,Visible=false,Parent=browser})
            create("TextLabel",{Size=UDim2.new(1,0,0,30),BackgroundTransparency=1,
                Text="Find a Roblox profile by exact username (not display name).",TextWrapped=true,
                TextColor3=Color3.fromRGB(210,200,230),TextSize=11,Font=Enum.Font.Gotham,
                TextXAlignment=Enum.TextXAlignment.Left,Parent=host})
            local input=styledBox(host,{Size=UDim2.new(1,-100,0,27),Position=UDim2.fromOffset(0,36),
                Text="",PlaceholderText="Username or @username",ClearTextOnFocus=false})
            local lookup=create("TextButton",{Size=UDim2.fromOffset(92,27),Position=UDim2.new(1,-92,0,36),
                BackgroundColor3=Color3.fromRGB(75,57,110),BorderSizePixel=0,Text="Find Profile",
                TextColor3=Color3.new(1,1,1),TextSize=11,Font=Enum.Font.GothamSemibold,Parent=host})
            create("UICorner",{CornerRadius=UDim.new(0,5),Parent=lookup})
            local status=create("TextLabel",{Size=UDim2.new(1,0,0,39),Position=UDim2.fromOffset(0,69),
                BackgroundTransparency=1,Text="Enter a username and press Find Profile or Enter.",TextWrapped=true,
                TextColor3=Color3.fromRGB(180,175,200),TextSize=10,Font=Enum.Font.Gotham,
                TextXAlignment=Enum.TextXAlignment.Left,Parent=host})
            local linkBox=styledBox(host,{Size=UDim2.new(1,0,0,27),Position=UDim2.fromOffset(0,114),
                Text="",PlaceholderText="Profile link appears here",ClearTextOnFocus=false,TextEditable=false})
            local copy=create("TextButton",{Size=UDim2.fromOffset(135,27),Position=UDim2.new(0.5,-67,0,149),
                BackgroundColor3=Color3.fromRGB(62,110,78),BorderSizePixel=0,Text="Copy Profile Link",
                TextColor3=Color3.new(1,1,1),TextSize=11,Font=Enum.Font.GothamSemibold,Parent=host})
            create("UICorner",{CornerRadius=UDim.new(0,5),Parent=copy})
            create("TextLabel",{Size=UDim2.new(1,0,0,40),Position=UDim2.fromOffset(0,182),
                BackgroundTransparency=1,
                Text="Open the link in your browser and use Roblox's Join button if offered."
                    .." This does not locate their server or bypass join settings.",TextWrapped=true,
                TextColor3=Color3.fromRGB(175,170,190),TextSize=10,Font=Enum.Font.Gotham,
                TextXAlignment=Enum.TextXAlignment.Left,Parent=host})
            local cache={}
            local cacheOrder={}
            local profileUrl=nil
            local generation=0
            local busy=false
            local disposed=false
            local function clearResult()
                generation+=1; profileUrl=nil; linkBox.Text=""
                status.Text="Enter a username and press Find Profile or Enter."
            end
            input:GetPropertyChangedSignal("Text"):Connect(clearResult)
            local function findProfile()
                if disposed or busy then return end
                local username=input.Text:match("^%s*(.-)%s*$"):gsub("^@","")
                if username=="" or not username:match("^[%w_]+$") then
                    clearResult(); status.Text="Use an exact Roblox username, not a display name or URL."; return
                end
                clearResult()
                local requestGeneration=generation
                busy=true; lookup.Text="Finding..."; status.Text="Looking up @"..username.."..."
                task.spawn(function()
                    local key=username:lower()
                    local ok,userId=pcall(function()
                        return cache[key] or Players:GetUserIdFromNameAsync(username)
                    end)
                    if disposed or not host.Parent or not screenGui.Parent then return end
                    busy=false; lookup.Text="Find Profile"
                    if ok and type(userId)=="number" and userId>0 then
                        if not cache[key] then
                            if #cacheOrder>=20 then cache[table.remove(cacheOrder,1)]=nil end
                            cache[key]=userId; table.insert(cacheOrder,key)
                        end
                        if requestGeneration~=generation then return end
                        profileUrl="https://www.roblox.com/users/"..string.format("%.0f",userId).."/profile"
                        linkBox.Text=profileUrl
                        status.Text="Found @"..username.." • User ID: "..tostring(userId)
                            ..". Copy the profile link below."
                    elseif requestGeneration==generation then
                        status.Text="Lookup failed: check the exact username, or try again later."
                    end
                end)
            end
            lookup.MouseButton1Click:Connect(findProfile)
            input.FocusLost:Connect(function(enterPressed) if enterPressed then findProfile() end end)
            copy.MouseButton1Click:Connect(function()
                if not profileUrl then status.Text="Find a profile first."; return end
                local ok=type(setclipboard)=="function" and pcall(setclipboard,profileUrl)
                status.Text=ok and "Profile link copied. Paste it into your browser."
                    or "Clipboard unavailable. Select and copy the link from the box manually."
            end)
            addCleanup(function() disposed=true; generation+=1 end)
            return function(visible) host.Visible=visible end
        end
        local showUsername=initializeUsernameSearch()
        local browserTab="public"
        local tabButtons={}
        local function setBrowserTab(tab)
            browserTab=tab
            publicHost.Visible=tab=="public"
            showFriends(tab=="friends")
            showUsername(tab=="username")
            for name,button in pairs(tabButtons) do
                button.BackgroundColor3=name==tab and Color3.fromRGB(92,68,137) or Color3.fromRGB(47,43,59)
            end
        end
        for index,tab in ipairs({{key="public",label="Public Servers"},{key="friends",label="Friends"},
            {key="username",label="Username"}}) do
            local button=create("TextButton",{Size=UDim2.new(1/3,-12,0,25),
                Position=UDim2.new((index-1)/3,10,0,54),BackgroundColor3=Color3.fromRGB(47,43,59),
                BorderSizePixel=0,Text=tab.label,TextColor3=Color3.fromRGB(230,225,240),TextSize=11,
                Font=Enum.Font.GothamSemibold,Parent=browser})
            create("UICorner",{CornerRadius=UDim.new(0,5),Parent=button})
            tabButtons[tab.key]=button
            button.MouseButton1Click:Connect(function() setBrowserTab(tab.key) end)
        end
        setBrowserTab("public")

        local function setStatus(message)
            panelStatus.Text=message
            browserStatus.Text=message
        end
        local function updateCurrentPing()
            local measurement=state.latencyApi.current()
            local live="Your NET "..state.latencyApi.ms(measurement.network).." | DATA "..state.latencyApi.ms(measurement.data)
            local record=measurement.recorded and state.latencyApi.get(game.PlaceId,game.JobId)
            local badge=record and (measurement.persisted and ("Saved: "..state.latencyApi.quality(record)) or "Recorded; not saved") or "Measuring..."
            if currentPing.Text~=live.." | "..badge then currentPing.Text=live.." | "..badge end
            local window=measurement.dataWindow or measurement.networkWindow
            local detail=measurement.warming and "Settling connection (2s); quick save in about 4s total..."
                or (window and ((window.count<5 and "Collecting quick reading" or (window.count<15 and "Quick reading" or "Full reading")).." "..(measurement.dataWindow and "data" or "network")..": "
                    ..state.latencyApi.ms(window.median).." median / "..state.latencyApi.ms(window.peak).." peak ("..window.count.."/15)")
                    or "Measurements unavailable; no latency is assumed.")
            if window and window.count<5 then detail=detail.."; needs 5 valid readings to save" end
            detail=detail.."\n"..state.latencyApi.status()
            local text=live.."\n"..detail
            if panelCurrent.Text~=text then panelCurrent.Text=text end
        end
        local function setBrowserOpen(visible)
            browser.Visible=visible==true
            state.serverBrowserVisible=browser.Visible
            if state.refreshLucidDock then state.refreshLucidDock() end
            if browser.Visible then
                updateCurrentPing()
                if browserTab=="friends" then showFriends(true) end
            end
        end
        state.toggleServerBrowser=function() setBrowserOpen(not browser.Visible) end
        closeBrowser.MouseButton1Click:Connect(function() setBrowserOpen(false) end)
        registerDetachableWindow(browser,function() return false end,function() return state.serverBrowserVisible==true end,
            function() end,setBrowserOpen)
        addCleanup(function()
            searchGeneration+=1
            state.serverBrowserVisible=false; state.toggleServerBrowser=nil
            if browser.Parent then browser:Destroy() end
        end)

        local function readFilters(pingBox,minBox,maxBox)
            filters.maxPing=math.clamp(math.floor(tonumber(pingBox.Text) or filters.maxPing),1,1000)
            filters.minPlayers=math.clamp(math.floor(tonumber(minBox.Text) or filters.minPlayers),1,1000)
            filters.maxPlayers=math.clamp(math.floor(tonumber(maxBox.Text) or filters.maxPlayers),filters.minPlayers,1000)
            for _,boxes in ipairs({{panelPing,panelMin,panelMax},{browserPing,browserMin,browserMax}}) do
                boxes[1].Text=tostring(filters.maxPing)
                boxes[2].Text=tostring(filters.minPlayers)
                boxes[3].Text=tostring(filters.maxPlayers)
            end
        end
        local function renderRows(parent,limit)
            for _,item in ipairs(parent:GetChildren()) do
                if item:IsA("TextButton") then item:Destroy() end
            end
            for index=1,math.min(#candidates,limit) do
                local server=candidates[index]
                local record=state.latencyApi.get(game.PlaceId,server.id)
                local fresh=state.latencyApi.fresh(record)
                local score=state.latencyApi.score(record)
                local measured=record and ((fresh and "Your " or "Old ")..(record.data and "data " or "net ")..state.latencyApi.ms(score).." ("..state.latencyApi.quality(record)..")") or "Unmeasured"
                local population=server.historyOnly and ("last seen "..tostring(server.playing).." players")
                    or (server.playing.."/"..server.maxPlayers.." players")
                local detail=record and ("Net "..state.latencyApi.ms(record.network and record.network.median)
                    .." / peak "..state.latencyApi.ms((record.data or record.network).peak).." / "..state.latencyApi.age(record))
                    or "Join to measure your connection"
                detail=detail..(server.historyOnly and " • saved, not live"
                    or (server.listPing and (" • list ~"..server.listPing.." ms (not yours)") or " • list ping unavailable"))
                local row=create("TextButton",{Size=UDim2.new(1,-5,0,40),
                    BackgroundColor3=server==selectedServer and Color3.fromRGB(62,105,80)
                        or Color3.fromRGB(47,43,59),BorderSizePixel=0,
                    Text=measured.." • "..population.." • "..tostring(server.id):sub(1,8).."\n"..detail,
                    TextWrapped=false,TextTruncate=Enum.TextTruncate.AtEnd,
                    TextColor3=Color3.fromRGB(230,225,240),TextSize=10,Font=Enum.Font.Gotham,
                    TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=index,Parent=parent})
                create("UICorner",{CornerRadius=UDim.new(0,4),Parent=row})
                row.MouseButton1Click:Connect(function()
                    selectedServer=server
                    selectedLabel.Text="Selected: "..tostring(server.id):sub(1,8)
                        .." • "..measured.."\n"..(record and ("Measured "..state.latencyApi.age(record)) or "Your ping is unknown until joining")
                    renderRows(panelResults,5)
                    renderRows(browserResults,50)
                end)
            end
        end
        local function sortCandidates()
            table.sort(candidates,function(a,b)
                local ar,br=state.latencyApi.get(game.PlaceId,a.id),state.latencyApi.get(game.PlaceId,b.id)
                local af,bf=state.latencyApi.fresh(ar),state.latencyApi.fresh(br)
                if sortByMeasured then
                    if af~=bf then return af end
                    if af then
                        local av,bv=state.latencyApi.score(ar),state.latencyApi.score(br)
                        if av~=bv then return av<bv end
                    elseif historyView and ar and br and ar.measuredAt~=br.measuredAt then return ar.measuredAt>br.measuredAt end
                end
                local ap,bp=a.listPing or math.huge,b.listPing or math.huge
                if ap~=bp then return ap<bp end
                if a.playing~=b.playing then return a.playing>b.playing end
                return tostring(a.id)<tostring(b.id)
            end)
        end
        local function showVisited(preserveSelection)
            local selectedId=preserveSelection and selectedServer and selectedServer.id
            searchGeneration+=1; historyView=true
            candidates={}; selectedServer=nil; selectedLabel.Text="Selected: none"
            for _,record in ipairs(state.latencyApi.records(game.PlaceId)) do
                local server={id=record.jobId,playing=record.playing or 0,maxPlayers=record.maxPlayers or 0,historyOnly=true}
                table.insert(candidates,server)
                if server.id==selectedId then selectedServer=server end
            end
            if selectedServer then selectedLabel.Text="Selected: "..tostring(selectedServer.id):sub(1,8).." • saved measurement (not live)" end
            sortCandidates(); renderRows(panelResults,5); renderRows(browserResults,50)
            setStatus(#candidates.." saved measurement(s). Counts are last seen; servers may have closed. Filters apply to public search, not history. "..state.latencyApi.status())
        end
        local function searchServers()
            searchGeneration+=1
            historyView=false
            local generation=searchGeneration
            candidates={}; selectedServer=nil; selectedLabel.Text="Selected: none"
            renderRows(panelResults,5); renderRows(browserResults,50)
            setStatus("Scanning up to 5 pages. Unknown personal ping stays unmeasured; Roblox list values are hints only.")
            task.spawn(function()
                local cursor=nil
                local seen={}
                local pages=0
                local failure=nil
                repeat
                    pages+=1
                    local url="https://games.roblox.com/v1/games/"..game.PlaceId
                        .."/servers/Public?sortOrder=Asc&limit=100"
                        ..(cursor and ("&cursor="..HttpService:UrlEncode(cursor)) or "")
                    local ok,response=pcall(function()
                        return HttpService:JSONDecode(game:HttpGet(url))
                    end)
                    if generation~=searchGeneration or not screenGui.Parent then return end
                    if not ok or type(response)~="table" or type(response.data)~="table" then
                        failure="Server list request failed"
                        break
                    end
                    for _,server in ipairs(response.data or {}) do
                        if type(server)=="table" then
                        local ping=tonumber(server.ping)
                        if not ping or ping~=ping or ping<=0 or ping>60000 then ping=nil end
                        local count=tonumber(server.playing)
                        local capacity=tonumber(server.maxPlayers)
                        local record=type(server.id)=="string" and state.latencyApi.get(game.PlaceId,server.id)
                        local fresh=state.latencyApi.fresh(record)
                        if type(server.id)=="string" and #server.id>0 and #server.id<=128 and server.id~=game.JobId and not seen[server.id]
                            and ((fresh and state.latencyApi.score(record)<=filters.maxPing) or (not fresh and filters.showUnmeasured))
                            and count and count==count and capacity and capacity==capacity and capacity>0 and capacity<=1000 and count>=filters.minPlayers
                            and count<=filters.maxPlayers and count<capacity then
                            seen[server.id]=true
                            table.insert(candidates,{id=server.id,listPing=ping and math.floor(ping+0.5) or nil,
                                playing=count,maxPlayers=capacity})
                        end
                        end
                    end
                    cursor=type(response.nextPageCursor)=="string" and response.nextPageCursor~="" and response.nextPageCursor or nil
                    if cursor and pages<5 then task.wait(0.2) end
                until not cursor or pages>=5 or generation~=searchGeneration or not screenGui.Parent
                if generation~=searchGeneration or not screenGui.Parent then return end
                sortCandidates()
                renderRows(panelResults,5)
                renderRows(browserResults,50)
                setStatus((failure and (failure.." • ") or "")..#candidates.." matches in "..pages
                    .." page(s). "..(sortByMeasured and "Your recent measurements first." or "Roblox estimates first (not your ping).")
                    .." Fresh = under 30m; recheck after network/VPN changes. Unknown ping is not guaranteed.")
            end)
        end
        local function joinSelected()
            if not selectedServer then setStatus("Select a server from the list first."); return end
            if selectedServer.id==game.JobId then setStatus("You are already in this server."); return end
            state.latencyApi.save()
            setStatus("Joining "..tostring(selectedServer.id):sub(1,8)..(selectedServer.historyOnly and " (saved server may have closed)..." or "..."))
            local ok,err=pcall(function()
                TeleportService:TeleportToPlaceInstance(game.PlaceId,selectedServer.id,LocalPlayer)
            end)
            if not ok then setStatus("Join failed: "..tostring(err)) end
        end
        findBrowser.MouseButton1Click:Connect(function()
            readFilters(browserPing,browserMin,browserMax)
            searchServers()
        end)
        joinBrowser.MouseButton1Click:Connect(joinSelected)
        visitedButton.MouseButton1Click:Connect(function() showVisited() end)
        sortButton.MouseButton1Click:Connect(function()
            sortByMeasured=not sortByMeasured
            sortButton.Text=sortByMeasured and "Sort: Your measured first" or "Sort: Roblox estimate"
            sortCandidates(); renderRows(panelResults,5); renderRows(browserResults,50)
            setStatus(sortButton.Text..". Roblox estimates are not your connection; old measurements are not guaranteed.")
        end)
        unknownButton.MouseButton1Click:Connect(function()
            filters.showUnmeasured=not filters.showUnmeasured
            unknownButton.Text=filters.showUnmeasured and "Unmeasured: Show" or "Unmeasured: Hide"
            readFilters(browserPing,browserMin,browserMax); searchServers()
        end)
        scanFromPanel=function()
            setBrowserTab("public")
            readFilters(panelPing,panelMin,panelMax)
            searchServers()
        end
        actionButton("Join Selected Server",joinSelected)
        actionButton("Open Server Browser",function() setBrowserOpen(true) end)
        actionButton("Visited Server Measurements",function()
            setBrowserTab("public"); setBrowserOpen(true); showVisited()
        end)
        local function shown(object)
            while object and object~=screenGui do
                if object:IsA("GuiObject") and not object.Visible then return false end
                object=object.Parent
            end
            return object==screenGui and screenGui.Enabled
        end
        local unsubscribe=state.latencyApi.subscribe(function(updated)
            if browser.Visible or shown(panelCurrent) then updateCurrentPing() end
            if updated and historyView and (browser.Visible or shown(panelResults)) then showVisited(true) end
        end)
        addCleanup(unsubscribe)
        updateCurrentPing()
    end)
end

-- Live diagnostics and a copyable report.
useCategory("Diagnostics")
do
    -- Client time() starts with the local game instance, not with this script.
    -- Anchor that elapsed value to a monotonic clock; never use server uptime.
    local session=sharedEnvironment.__LUCID_SERVER_TIME
    if type(session)~="table" or session.dataModel~=game or session.jobId~=game.JobId
        or session.placeId~=game.PlaceId or session.userId~=LocalPlayer.UserId
        or type(session.clockStart)~="number" or type(session.elapsedAtStart)~="number" then
        local ok,elapsed=pcall(time)
        local valid=ok and type(elapsed)=="number" and elapsed==elapsed and elapsed>=0 and elapsed<math.huge
        session={dataModel=game,jobId=game.JobId,placeId=game.PlaceId,userId=LocalPlayer.UserId,
            clockStart=os.clock(),elapsedAtStart=valid and elapsed or 0,fromClient=valid}
        sharedEnvironment.__LUCID_SERVER_TIME=session
    end
    -- One shared, manual chat sender keeps both timer and kill announcements
    -- single-flight and subject to the same five-second cooldown.
    local sending=false
    local lastSend=-math.huge
    state.sendPublicChat=function(text)
        if sending or os.clock()-lastSend<5 then return false,"Wait a few seconds before sharing again" end
        local channels=TextChatService:FindFirstChild("TextChannels")
        local channel=channels and channels:FindFirstChild("RBXGeneral")
        if not channel or not channel:IsA("TextChannel") then return false,"Public chat is unavailable" end
        sending=true; lastSend=os.clock()
        local ok,result=pcall(function() return channel:SendAsync(text) end)
        sending=false
        if not ok then return false,"Chat could not send the message: "..tostring(result) end
        if not result or result.Status~=Enum.TextChatMessageStatus.Success then
            return false,"Chat did not confirm delivery; check your chat permissions"
        end
        return true,text
    end
    local function duration()
        local seconds=math.floor(session.elapsedAtStart+math.max(0,os.clock()-session.clockStart))
        return string.format("%02d:%02d:%02d",math.floor(seconds/3600),math.floor(seconds/60)%60,seconds%60)
    end
    state.serverTimeApi={
        show=function()
            local message="Time in this server: "..duration()
                ..(session.fromClient and "" or " (since Lucid loaded)")
            notifyLucid("Server time",message,Color3.fromRGB(160,190,245))
            return true,message
        end,
        announce=function(language)
            local text
            if language=="pt" then
                text=(session.fromClient and "Estou neste servidor há " or "Estou contando meu tempo neste servidor há ")
                    ..duration()..(session.fromClient and "" or " (desde que o Lucid carregou)")
            else
                text=(session.fromClient and "I've been on this server for " or "I've been tracking time on this server for ")
                    ..duration()..(session.fromClient and "" or " (since Lucid loaded)")
            end
            local ok,message=state.sendPublicChat(text)
            notifyLucid(ok and "Server time shared" or "Server time not sent",message,
                ok and Color3.fromRGB(75,210,120) or Color3.fromRGB(230,90,105))
            return ok,message
        end,
    }
    addCleanup(function() state.serverTimeApi=nil; state.sendPublicChat=nil end)
end
do
    sectionLabel("Session Eliminations",nextOrder())
    local row=rowFrame(nextOrder(),40)
    local label=create("TextLabel",{Size=UDim2.fromScale(1,1),BackgroundTransparency=1,
        Text="Eliminations: 0 | Waiting for KillConfirmed",TextSize=11,
        TextColor3=Color3.fromRGB(210,210,220),Font=Enum.Font.Gotham,
        TextWrapped=true,TextXAlignment=Enum.TextXAlignment.Left,Parent=row})
    local session=sharedEnvironment.__LUCID_ELIMINATIONS
    if type(session)~="table" or session.jobId~=game.JobId or session.placeId~=game.PlaceId then
        session={jobId=game.JobId,placeId=game.PlaceId,count=0}
        sharedEnvironment.__LUCID_ELIMINATIONS=session
    end
    local remote=nil
    local remoteConnection=nil
    local function refresh()
        label.Text=string.format("Eliminations: %d | %s",session.count,
            remote and "Tracking server confirmations" or "Waiting for KillConfirmed")
        if state.refreshDockKillCount then state.refreshDockKillCount(session.count,remote~=nil) end
    end
    state.killCounterApi={
        getCount=function() return session.count end,
        announce=function(language)
            if not remote and session.count==0 then return false,"No server kill-confirmation feed is available" end
            local text=(language=="pt" and "numero de kills pegas nesse server "
                or "kill count in this server ")..tostring(session.count)
            return state.sendPublicChat(text)
        end,
    }
    state.announceKillCount=function(language)
        local ok,message=state.killCounterApi.announce(language)
        notifyLucid(ok and "Kill count shared" or "Kill count not sent",message,
            ok and Color3.fromRGB(75,210,120) or Color3.fromRGB(230,90,105))
        return ok,message
    end
    actionButton("Share Kill Count in Chat",function() state.announceKillCount() end)
    local function bind()
        local remotes=game:GetService("ReplicatedStorage"):FindFirstChild("Remotes")
        local found=remotes and remotes:FindFirstChild("KillConfirmed")
        if found==remote then return end
        if remoteConnection then remoteConnection:Disconnect(); remoteConnection=nil end
        remote=found and found:IsA("RemoteEvent") and found or nil
        if remote then
            remoteConnection=remote.OnClientEvent:Connect(function()
                session.count+=1; refresh()
            end)
        end
        refresh()
    end
    bind(); refresh()
    track(game:GetService("ReplicatedStorage").DescendantAdded:Connect(function(item)
        if item.Name=="KillConfirmed" or item.Name=="Remotes" then bind() end
    end))
    track(game:GetService("ReplicatedStorage").DescendantRemoving:Connect(function(item)
        if item==remote then
            if remoteConnection then remoteConnection:Disconnect(); remoteConnection=nil end
            remote=nil; refresh()
        end
    end))
    addCleanup(function()
        if remoteConnection then remoteConnection:Disconnect() end
        state.refreshDockKillCount=nil; state.announceKillCount=nil; state.killCounterApi=nil
    end)
end
do
    local meta=categoryMeta.Diagnostics
    state.toggleDiagnosticsDock=function(force)
        local showing=meta.body.Parent~=meta.wrapper and meta.dock.Visible
        local show=force==nil and not showing or force==true
        meta.setDetached(show)
        if show then meta.revealDock() end
        if state.refreshLucidDock then state.refreshLucidDock() end
    end
    track(meta.dock:GetPropertyChangedSignal("Visible"):Connect(function()
        if state.refreshLucidDock then state.refreshLucidDock() end
    end))
    addCleanup(function() state.toggleDiagnosticsDock=nil end)
end
sectionLabel("Explorer", nextOrder())
local function unloadDexPlusPlus()
    local containers={CoreGui,LocalPlayer:FindFirstChildOfClass("PlayerGui")}
    if type(gethui)=="function" then
        local ok,hiddenUi=pcall(gethui)
        if ok and hiddenUi then table.insert(containers,hiddenUi) end
    end
    local removed=0
    local visited={}
    for _,gui in ipairs(sharedEnvironment.__LUCID_DEX_GUIS or {}) do
        if typeof(gui)=="Instance" and gui.Parent then
            removed+=1
            pcall(function() gui:Destroy() end)
        end
    end
    sharedEnvironment.__LUCID_DEX_GUIS=nil
    for _,container in ipairs(containers) do
        if container and not visited[container] then
            visited[container]=true
            for _,gui in ipairs(container:GetChildren()) do
                if gui.Name:sub(1,5)=="_DPP_" then
                    removed=removed+1
                    pcall(function() gui:Destroy() end)
                end
            end
        end
    end
    sharedEnvironment.__LUCID_DEX_LOADING=nil
    return removed
end
actionButton("Launch Dex++ Explorer", function(button)
    if sharedEnvironment.__LUCID_DEX_LOADING then
        button.Text="Dex++ is already loading"
        task.delay(1.5,function() if button.Parent then button.Text="Launch Dex++ Explorer" end end)
        return
    end
    if type(loadstring)~="function" then
        button.Text="Executor has no loadstring"
        return
    end
    local loadToken={}
    sharedEnvironment.__LUCID_DEX_LOADING=loadToken
    button.Text="Loading Dex++..."
    task.spawn(function()
        local previous={}
        local dexContainers={CoreGui,LocalPlayer:FindFirstChildOfClass("PlayerGui")}
        if type(gethui)=="function" then
            local ok,hiddenUi=pcall(gethui)
            if ok and hiddenUi then table.insert(dexContainers,hiddenUi) end
        end
        for _,container in ipairs(dexContainers) do
            if container then for _,gui in ipairs(container:GetChildren()) do previous[gui]=true end end
        end
        local fetched, source=pcall(function()
            -- Moon Dex is the compatibility variant exposed by Infinite Yield as
            -- `mdex`. Dex++ 3.0 currently throws while inspecting its internal
            -- ImageButton named "Up" on some executors (missing `Arrow`).
            return game:HttpGet("https://raw.githubusercontent.com/infyiff/backup/main/dex.lua")
        end)
        local launched=false
        if sharedEnvironment.__LUCID_DEX_LOADING==loadToken and fetched and type(source)=="string" and #source>0 then
            -- This Dex build sometimes creates scroll buttons without their
            -- decorative Arrow child. Keep scrolling functional without
            -- repeatedly erroring when the optional icon is absent.
            source=source:gsub("button1%.Arrow:GetChildren%(%)",
                '(button1:FindFirstChild("Arrow") and button1.Arrow:GetChildren() or {})')
            source=source:gsub("button2%.Arrow:GetChildren%(%)",
                '(button2:FindFirstChild("Arrow") and button2.Arrow:GetChildren() or {})')
            local compiled, dexChunk=pcall(loadstring,source)
            if compiled and type(dexChunk)=="function" then launched=pcall(dexChunk) end
        end
        if launched then
            local created={}
            for _,container in ipairs(dexContainers) do
                if container then
                    for _,gui in ipairs(container:GetChildren()) do
                        if not previous[gui] and gui~=screenGui then table.insert(created,gui) end
                    end
                end
            end
            sharedEnvironment.__LUCID_DEX_GUIS=created
        end
        if sharedEnvironment.__LUCID_DEX_LOADING==loadToken then
            sharedEnvironment.__LUCID_DEX_LOADING=nil
        end
        if button.Parent then
            button.Text=launched and "Dex++ launched" or "Dex++ failed to load"
            task.delay(1.5,function() if button.Parent then button.Text="Launch Dex++ Explorer" end end)
        end
    end)
end,Color3.fromRGB(70,52,115))
actionButton("Unload Dex++",function(button)
    local removed=unloadDexPlusPlus()
    button.Text=removed>0 and ("Dex++ unloaded ("..removed..")") or "Dex++ is not running"
    task.delay(1.5,function() if button.Parent then button.Text="Unload Dex++" end end)
end,Color3.fromRGB(105,48,62))
sectionLabel("Live Character Report", nextOrder())
create("TextLabel",{Size=UDim2.new(1,0,0,18),BackgroundTransparency=1,
    Text="Lucid Panel v6.0.115 | Modular UI",TextColor3=Color3.fromRGB(170,155,220),
    TextSize=10,Font=Enum.Font.GothamSemibold,LayoutOrder=nextOrder(),Parent=currentSection})
local diagnosticsLabel = create("TextLabel", { Size=UDim2.new(1,0,0,108), BackgroundColor3=Color3.fromRGB(35,33,48),
    BorderSizePixel=0, Text="Waiting for character...", TextColor3=Color3.fromRGB(205,205,220), TextSize=11,
    Font=Enum.Font.Code, TextWrapped=true, AutomaticSize=Enum.AutomaticSize.Y, TextXAlignment=Enum.TextXAlignment.Left,
    TextYAlignment=Enum.TextYAlignment.Top, LayoutOrder=nextOrder(), Parent=currentSection })
create("UICorner", { CornerRadius=UDim.new(0,6), Parent=diagnosticsLabel })
actionButton("Copy Diagnostic Report", function(button)
    if not setclipboard then button.Text="Clipboard unavailable"; return end
    if state.updateDiagnostics then state.updateDiagnostics() end
    local ok=pcall(setclipboard,diagnosticsLabel.Text)
    button.Text=ok and "Report copied" or "Copy failed"
end)
do
    sectionLabel("Velocity Test",nextOrder())
    local window=create("Frame",{Name="LucidVelocityMonitor",Size=UDim2.fromOffset(255,132),
        Position=UDim2.new(1,-275,0.5,-66),BackgroundColor3=Color3.fromRGB(24,22,34),
        BackgroundTransparency=0.12,BorderSizePixel=0,Visible=false,Active=true,Draggable=true,
        ZIndex=160,Parent=screenGui})
    create("UICorner",{CornerRadius=UDim.new(0,8),Parent=window})
    create("UIStroke",{Color=Color3.fromRGB(105,80,170),Thickness=1,Parent=window})
    create("TextLabel",{Size=UDim2.new(1,-42,0,28),Position=UDim2.fromOffset(9,2),
        BackgroundTransparency=1,Text="Velocity Monitor • studs/s",TextSize=12,
        TextColor3=Color3.fromRGB(225,215,245),Font=Enum.Font.GothamSemibold,
        TextXAlignment=Enum.TextXAlignment.Left,ZIndex=161,Parent=window})
    local close=create("TextButton",{Size=UDim2.fromOffset(25,23),Position=UDim2.new(1,-30,0,4),
        BackgroundColor3=Color3.fromRGB(105,48,62),BorderSizePixel=0,Text="X",TextSize=11,
        TextColor3=Color3.new(1,1,1),Font=Enum.Font.GothamBold,ZIndex=161,Parent=window})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=close})
    local readout=create("TextLabel",{Size=UDim2.new(1,-18,1,-38),Position=UDim2.fromOffset(9,32),
        BackgroundTransparency=1,Text="Waiting for character...",TextSize=12,
        TextColor3=Color3.fromRGB(205,225,215),Font=Enum.Font.Code,
        TextXAlignment=Enum.TextXAlignment.Left,TextYAlignment=Enum.TextYAlignment.Top,
        ZIndex=161,Parent=window})
    local connection=nil
    local character,root=nil,nil
    local peaks={}
    local head,tail=1,0
    local displayElapsed=0
    local function resetSamples()
        table.clear(peaks); head=1; tail=0; displayElapsed=0
    end
    local function setMonitor(on)
        if connection then connection:Disconnect(); connection=nil end
        window.Visible=on
        character=nil; root=nil; resetSamples()
        if not on then return end
        readout.Text="Waiting for character..."
        connection=RunService.Heartbeat:Connect(function(dt)
            if character~=LocalPlayer.Character then
                character=LocalPlayer.Character; root=nil; resetSamples()
            end
            if not root or not root.Parent then
                root=character and character:FindFirstChild("HumanoidRootPart")
            end
            if not root then
                resetSamples()
                if readout.Text~="Waiting for character..." then readout.Text="Waiting for character..." end
                return
            end
            local velocity=root.AssemblyLinearVelocity
            local speed=velocity.Magnitude
            local now=os.clock()
            -- A monotonic queue retains the rolling maximum without rescanning samples.
            while head<=tail and now-peaks[head].time>1 do peaks[head]=nil; head+=1 end
            while head<=tail and peaks[tail].speed<=speed do peaks[tail]=nil; tail-=1 end
            if head>tail then head=1; tail=0 end
            tail+=1; peaks[tail]={time=now,speed=speed}
            displayElapsed+=dt
            if displayElapsed<0.2 then return end
            displayElapsed=displayElapsed%0.2
            local text=string.format("Current:       %7.1f\nPeak (last 1s): %7.1f\nHorizontal:    %7.1f\nVertical:      %+7.1f",speed,
                peaks[head].speed,Vector3.new(velocity.X,0,velocity.Z).Magnitude,velocity.Y)
            if readout.Text~=text then readout.Text=text end
        end)
    end
    createToggle("Velocity Test Monitor",nextOrder(),false,setMonitor)
    close.MouseButton1Click:Connect(function()
        local setter=toggleRegistry["Velocity Test Monitor"]
        if setter then setter(false) else setMonitor(false) end
    end)
    addCleanup(function() setMonitor(false) end)
end
-- Received-chat history only. No chat callback replacement, remote interception,
-- historical backfill, automatic file export or chat-permission workarounds.
do
local function initializeChatLog()
    local function createChatLogStore(onChange)
        local records, ids = {}, {}
        local paused = false
        local api = {}
        local function limited(text, limit)
            text = tostring(text or "")
            local ok, offset = pcall(utf8.offset, text, limit+1)
            if ok then return offset and (text:sub(1,offset-1).."...") or text end
            return text:sub(1,limit)
        end
        function api.append(userId, username, displayName, channel, text, messageId)
            if paused or type(text)~="string" or text=="" then return end
            local id = type(messageId)=="string" and messageId~="" and messageId or nil
            if id and ids[id] then return end
            local record = {userId=userId, username=limited(username,96), displayName=limited(displayName,96),
                channel=limited(channel,96), text=limited(text,2000), id=id, stamp=os.date("%H:%M:%S")}
            record.search=(record.username.." "..record.displayName.." "..record.channel.." "..record.text):lower()
            table.insert(records,record)
            if id then ids[id]=true end
            if #records>500 then local old=table.remove(records,1); if old.id then ids[old.id]=nil end end
            onChange()
        end
        function api.receive(message)
            if not message then return end
            local source=message.TextSource
            -- Sending/failed local echoes are not confirmed, filtered chat.
            if source and message.Status~=Enum.TextChatMessageStatus.Success then return end
            local userId=source and source.UserId
            local player=type(userId)=="number" and Players:GetPlayerByUserId(userId)
            local username=player and player.Name or (userId and ("User "..tostring(userId)) or "System")
            api.append(userId,username,player and player.DisplayName or username,
                message.TextChannel and message.TextChannel.Name or "System",message.Text,message.MessageId)
        end
        function api.matches(query)
            query=tostring(query or ""):lower()
            local result={}
            for _,record in ipairs(records) do
                if query=="" or record.search:find(query,1,true) then table.insert(result,record) end
            end
            return result
        end
        function api.format(record)
            local name=record.displayName==record.username and record.username or (record.displayName.." (@"..record.username..")")
            return "["..record.stamp.."] ["..record.channel.."] "..name..": "..record.text
        end
        function api.copyText(query)
            local lines={}
            for _,record in ipairs(api.matches(query)) do table.insert(lines,api.format(record)) end
            return table.concat(lines,"\n")
        end
        function api.clear() table.clear(records); table.clear(ids); onChange() end
        function api.pause(value) paused=value==true; onChange() end
        function api.isPaused() return paused end
        function api.count() return #records end
        return api
    end

    local opened,pinned,minimized,disposed=false,false,false,false
    local captureAvailable=true
    local pending,dirtyFilter,wantBottom=false,true,false
    local filtered,pool={},{}
    local selected=nil
    local requestRefresh=function() end
    local store=createChatLogStore(function() requestRefresh(true,true) end)
    local window=create("Frame",{Name="LucidChatLog",Size=UDim2.fromOffset(540,470),Position=UDim2.new(0.5,-270,0.5,-235),
        BackgroundColor3=Color3.fromRGB(23,21,32),BorderSizePixel=0,Visible=false,Active=true,Parent=screenGui})
    create("UICorner",{CornerRadius=UDim.new(0,8),Parent=window})
    local title=create("Frame",{Size=UDim2.new(1,0,0,34),BackgroundColor3=Color3.fromRGB(39,32,58),BorderSizePixel=0,Active=true,Parent=window})
    create("TextLabel",{Size=UDim2.new(1,-130,1,0),Position=UDim2.fromOffset(10,0),BackgroundTransparency=1,
        Text="Chat Log",TextColor3=Color3.fromRGB(230,220,250),TextSize=13,Font=Enum.Font.GothamSemibold,
        TextXAlignment=Enum.TextXAlignment.Left,Parent=title})
    local function button(parent,text,width,x,y)
        local b=create("TextButton",{Size=UDim2.fromOffset(width,24),Position=UDim2.fromOffset(x,y),
            BackgroundColor3=Color3.fromRGB(54,46,76),BorderSizePixel=0,Text=text,TextSize=10,
            TextColor3=Color3.fromRGB(230,225,240),Font=Enum.Font.Gotham,Parent=parent})
        b:SetAttribute("LucidThemeBackgroundRole","surface2")
        if state.themeNewInstance then state.themeNewInstance(b) end
        create("UICorner",{CornerRadius=UDim.new(0,5),Parent=b}); return b
    end
    local close=button(title,"X",28,0,5); close.Position=UDim2.new(1,-33,0,5)
    close:SetAttribute("LucidKeepColors",true)
    close.BackgroundColor3=Color3.fromRGB(105,65,75)
    local mini=button(title,"-",28,0,5); mini.Position=UDim2.new(1,-65,0,5)
    local pin=button(title,"Pin",42,0,5); pin.Position=UDim2.new(1,-111,0,5)
    local body=create("Frame",{Position=UDim2.fromOffset(10,40),Size=UDim2.new(1,-20,1,-50),BackgroundTransparency=1,Parent=window})
    local pause=button(body,"Pause",60,0,0)
    local clear=button(body,"Clear",52,66,0)
    local copy=button(body,"Copy Filtered",94,124,0)
    local copySelected=button(body,"Copy Selected",98,224,0)
    local saveTxt=button(body,"Save TXT",70,328,0)
    local search=styledBox(body,{Size=UDim2.new(1,0,0,26),Position=UDim2.fromOffset(0,30),Text="",PlaceholderText="Search player, channel or message"})
    local status=create("TextLabel",{Size=UDim2.new(1,0,0,18),Position=UDim2.fromOffset(0,59),BackgroundTransparency=1,
        Text="Waiting for received chat...",TextSize=10,TextColor3=Color3.fromRGB(175,165,200),Font=Enum.Font.Gotham,
        TextXAlignment=Enum.TextXAlignment.Left,Parent=body})
    local list=create("ScrollingFrame",{Position=UDim2.fromOffset(0,81),Size=UDim2.new(1,0,1,-195),BackgroundColor3=Color3.fromRGB(28,25,39),
        BorderSizePixel=0,ScrollBarThickness=5,CanvasSize=UDim2.fromOffset(0,0),Parent=body})
    local detail=create("ScrollingFrame",{Position=UDim2.new(0,0,1,-106),Size=UDim2.new(1,0,0,84),BackgroundColor3=Color3.fromRGB(32,28,44),
        BorderSizePixel=0,ScrollBarThickness=4,AutomaticCanvasSize=Enum.AutomaticSize.Y,CanvasSize=UDim2.fromOffset(0,0),Parent=body})
    local detailText=create("TextLabel",{Position=UDim2.fromOffset(5,3),Size=UDim2.new(1,-14,0,0),AutomaticSize=Enum.AutomaticSize.Y,
        BackgroundTransparency=1,RichText=false,Text="Select a message to read it in full.",TextSize=11,Font=Enum.Font.Gotham,
        TextWrapped=true,TextXAlignment=Enum.TextXAlignment.Left,TextYAlignment=Enum.TextYAlignment.Top,
        TextColor3=Color3.fromRGB(225,220,235),Parent=detail})
    create("TextLabel",{Position=UDim2.new(0,0,1,-18),Size=UDim2.new(1,-16,0,18),BackgroundTransparency=1,
        Text="Max 500 retained. Save TXT exports the search results to LucidPanel/ChatLogs/.",TextSize=9,
        TextColor3=Color3.fromRGB(160,150,180),Font=Enum.Font.Gotham,TextXAlignment=Enum.TextXAlignment.Left,Parent=body})
    local resize=makeResizableWindow(window,420,360)
    local layoutEntry
    pin:SetAttribute("LucidKeepColors",true)
    local function setPinned(value)
        pinned=value==true
        pin.Text=pinned and "ON" or "Pin"
        pin.BackgroundColor3=pinned and Color3.fromRGB(150,115,45) or Color3.fromRGB(65,58,85)
    end
    setPinned(false)
    local function setOpen(value)
        opened=value==true; window.Visible=opened and not state.photoModeEnabled
        if opened and not minimized then requestRefresh(true,true) end
    end
    local function setMinimized(value)
        if minimized==value then return end
        if value then layoutEntry.expandedHeight=window.Size.Y.Offset end
        minimized=value
        body.Visible=not value; resize.Visible=not value
        window.Size=UDim2.fromOffset(window.Size.X.Offset,value and 34 or layoutEntry.expandedHeight)
        mini.Text=value and "+" or "-"
        if not value then requestRefresh(true,false) end
    end
    requestRefresh=function(rebuild,follow)
        dirtyFilter=dirtyFilter or rebuild==true
        if not window.Visible or minimized or disposed then return end
        local bottom=list.CanvasPosition.Y>=math.max(0,list.CanvasSize.Y.Offset-list.AbsoluteSize.Y)-10
        wantBottom=wantBottom or (follow==true and bottom)
        if pending then return end
        pending=true
        task.defer(function()
            pending=false
            if disposed or not window.Visible or minimized then return end
            if dirtyFilter then filtered=store.matches(search.Text); dirtyFilter=false end
            list.CanvasSize=UDim2.fromOffset(0,#filtered*64)
            if wantBottom then
                wantBottom=false
                local y=math.max(0,#filtered*64-list.AbsoluteSize.Y)
                if list.CanvasPosition.Y~=y then list.CanvasPosition=Vector2.new(0,y) end
            end
            local clampedY=math.clamp(list.CanvasPosition.Y,0,math.max(0,#filtered*64-list.AbsoluteSize.Y))
            if list.CanvasPosition.Y~=clampedY then list.CanvasPosition=Vector2.new(0,clampedY) end
            status.Text=(not captureAvailable and "Chat API unavailable" or (store.isPaused() and "Paused" or "Recording"))
                .." | "..store.count().."/500 retained | "..#filtered.." matches"
            local first=math.max(1,math.floor(list.CanvasPosition.Y/64)+1)
            local needed=math.min(50,math.ceil(list.AbsoluteSize.Y/64)+2)
            for i=1,needed do
                if not pool[i] then
                    local row=create("TextButton",{Size=UDim2.new(1,-8,0,60),BackgroundColor3=Color3.fromRGB(39,34,53),BorderSizePixel=0,
                        RichText=false,TextSize=11,Font=Enum.Font.Gotham,TextWrapped=true,TextTruncate=Enum.TextTruncate.AtEnd,
                        TextXAlignment=Enum.TextXAlignment.Left,TextYAlignment=Enum.TextYAlignment.Top,
                        TextColor3=Color3.fromRGB(225,220,235),Parent=list})
                    local slot={row=row}; pool[i]=slot
                    row.MouseButton1Click:Connect(function()
                        selected=slot.record; detailText.Text=selected and store.format(selected) or "Select a message."
                        detail.CanvasPosition=Vector2.new(0,0)
                    end)
                end
                local slot=pool[i]; local index=first+i-1; slot.record=filtered[index]
                slot.row.Visible=slot.record~=nil
                if slot.record then slot.row.Position=UDim2.fromOffset(3,(index-1)*64); slot.row.Text=store.format(slot.record) end
            end
            for i=needed+1,#pool do pool[i].row.Visible=false; pool[i].record=nil end
        end)
    end
    local function copyText(text)
        local ok=type(setclipboard)=="function" and pcall(setclipboard,text)
        notifyLucid(ok and "Chat Log copied" or "Copy unavailable",ok and "Copied to clipboard (no file saved)." or "Clipboard API unavailable or failed.")
    end
    local exporting=false
    local function saveTextFile()
        if exporting then return false,"An export is already in progress." end
        if type(writefile)~="function" then return false,"Executor file API unavailable." end
        local query=search.Text
        local entries=store.matches(query)
        if #entries==0 then return false,"No retained messages match the current search." end
        exporting=true
        local ok,result,verified=pcall(function()
            for _,folder in ipairs({"LucidPanel","LucidPanel/ChatLogs"}) do
                if type(isfolder)=="function" then
                    if not isfolder(folder) then
                        if type(makefolder)~="function" then error("Folder creation API unavailable") end
                        makefolder(folder)
                    end
                elseif type(makefolder)=="function" then
                    -- Some executors raise on an existing folder. The write
                    -- below still reports missing-folder/permission failures.
                    pcall(makefolder,folder)
                end
            end
            local stamp=os.date("!%Y%m%d_%H%M%S")
            local job=tostring(game.JobId):gsub("[^%w%-]",""):sub(1,8)
            if job=="" then job="local" end
            local unique=HttpService:GenerateGUID(false):gsub("[^%w]","")
            local path="LucidPanel/ChatLogs/chat_"..tostring(game.PlaceId):gsub("[^%w]","").."_"..job.."_"..stamp.."_"..unique..".txt"
            if type(isfile)=="function" and isfile(path) then error("Export already exists; try again") end
            local lines={"Lucid Chat Log","Exported (UTC): "..os.date("!%Y-%m-%d %H:%M:%S"),
                "PlaceId: "..tostring(game.PlaceId),"JobId: "..tostring(game.JobId),
                "Search: "..string.format("%q",query),"Messages: "..#entries,
                "Received messages only; up to 500 retained. No earlier/unavailable chat.",""}
            for _,entry in ipairs(entries) do table.insert(lines,store.format(entry)) end
            local text=table.concat(lines,"\n").."\n"
            writefile(path,text)
            local canVerify=type(readfile)=="function"
            if canVerify and readfile(path)~=text then error("Saved-file verification failed") end
            return path,canVerify
        end)
        exporting=false
        if not ok then return false,tostring(result):sub(1,200) end
        return true,result,verified
    end
    local function exportTextFile()
        local ok,result,verified=saveTextFile()
        notifyLucid(ok and "Chat Log saved" or "Chat Log save failed",
            ok and (result..(verified and " (verified)" or " (written; verification unavailable)")) or result)
        return ok,result
    end
    pause.MouseButton1Click:Connect(function() store.pause(not store.isPaused()); pause.Text=store.isPaused() and "Resume" or "Pause" end)
    clear.MouseButton1Click:Connect(function() selected=nil; detailText.Text="Select a message to read it in full."; store.clear() end)
    copy.MouseButton1Click:Connect(function() copyText(store.copyText(search.Text)) end)
    copySelected.MouseButton1Click:Connect(function() if selected then copyText(store.format(selected)) else notifyLucid("Chat Log","Select a message first.") end end)
    saveTxt.MouseButton1Click:Connect(exportTextFile)
    track(search:GetPropertyChangedSignal("Text"):Connect(function() list.CanvasPosition=Vector2.new(0,0); requestRefresh(true,false) end))
    track(list:GetPropertyChangedSignal("CanvasPosition"):Connect(function() requestRefresh(false,false) end))
    track(list:GetPropertyChangedSignal("AbsoluteSize"):Connect(function() requestRefresh(false,false) end))
    track(window:GetPropertyChangedSignal("Visible"):Connect(function() if window.Visible then requestRefresh(true,false) end end))
    pin.MouseButton1Click:Connect(function() setPinned(not pinned) end)
    close.MouseButton1Click:Connect(function() setOpen(false) end)
    mini.MouseButton1Click:Connect(function() setMinimized(not minimized) end)
    -- Title-only dragging leaves the search, selection and scroll inputs alone.
    local drag,startPointer,startPosition
    title.InputBegan:Connect(function(input)
        if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
            drag=input; startPointer=input.Position; startPosition=window.Position
        end
    end)
    track(UserInputService.InputChanged:Connect(function(input)
        if drag and (input==drag or input.UserInputType==Enum.UserInputType.MouseMovement) then
            local delta=input.Position-startPointer
            window.Position=UDim2.new(startPosition.X.Scale,startPosition.X.Offset+delta.X,startPosition.Y.Scale,startPosition.Y.Offset+delta.Y)
        end
    end))
    track(UserInputService.InputEnded:Connect(function(input) if input==drag then drag=nil end end))
    track(UserInputService.WindowFocusReleased:Connect(function() drag=nil end))
    local legacyConnections={}
    local legacyOk,legacy=pcall(function() return TextChatService.ChatVersion==Enum.ChatVersion.LegacyChatService end)
    if legacyOk and legacy then
        local function bind(player)
            if legacyConnections[player] then return end
            legacyConnections[player]=player.Chatted:Connect(function(text)
                store.append(player.UserId,player.Name,player.DisplayName,"Legacy",text)
            end)
        end
        for _,player in ipairs(Players:GetPlayers()) do bind(player) end
        track(Players.PlayerAdded:Connect(bind))
        track(Players.PlayerRemoving:Connect(function(player)
            if legacyConnections[player] then legacyConnections[player]:Disconnect(); legacyConnections[player]=nil end
        end))
    else
        local ok,connection=pcall(function()
            return TextChatService.MessageReceived:Connect(function(message) if not disposed then store.receive(message) end end)
        end)
        captureAvailable=ok
        if ok then track(connection) end
    end
    layoutEntry=registerDetachableWindow(window,function() return pinned end,function() return opened end,setPinned,setOpen,
        function() return minimized end,setMinimized)
    state.chatLogApi={open=function() setOpen(true) end,close=function() setOpen(false) end,save=exportTextFile}
    sectionLabel("Chat Log",nextOrder())
    actionButton("Open Chat Log",function() setOpen(true) end)
    addCleanup(function()
        disposed=true; store.pause(true)
        for _,connection in pairs(legacyConnections) do connection:Disconnect() end
        table.clear(legacyConnections); state.chatLogApi=nil; if window.Parent then window:Destroy() end
    end)
end
initializeChatLog()
end

sectionLabel("Notification Center",nextOrder())
local notificationHistoryLabel=create("TextLabel",{Size=UDim2.new(1,0,0,112),BackgroundColor3=Color3.fromRGB(28,26,38),
    BorderSizePixel=0,Text="No notifications yet",TextColor3=Color3.fromRGB(205,200,218),TextSize=10,Font=Enum.Font.Code,
    TextWrapped=true,TextXAlignment=Enum.TextXAlignment.Left,TextYAlignment=Enum.TextYAlignment.Top,
    LayoutOrder=nextOrder(),Parent=currentSection})
create("UICorner",{CornerRadius=UDim.new(0,6),Parent=notificationHistoryLabel})
state.refreshNotificationHistory=function()
    if not notificationHistoryLabel.Parent then return end
    local lines={}
    for index=1,math.min(6,#state.notificationHistory) do
        local entry=state.notificationHistory[index]
        table.insert(lines,string.format("%s  %s — %s",entry.time,entry.title,entry.message))
    end
    notificationHistoryLabel.Text=#lines>0 and table.concat(lines,"\n") or "No notifications yet"
end
local notificationLevelButton=actionButton("Notifications: "..state.notificationLevel,function(button)
    local levels={"All","Important","Errors","Off"}
    local index=table.find(levels,state.notificationLevel) or 1
    state.notificationLevel=levels[index%#levels+1]
    button.Text="Notifications: "..state.notificationLevel
end)
actionButton("Copy Notification History",function(button)
    local lines={}
    for index=#state.notificationHistory,1,-1 do
        local entry=state.notificationHistory[index]
        table.insert(lines,string.format("[%s] %s — %s",entry.time,entry.title,entry.message))
    end
    if setclipboard then setclipboard(table.concat(lines,"\n")); button.Text="History copied" else button.Text="Clipboard unavailable" end
end)
actionButton("Clear Notification History",function(button)
    table.clear(state.notificationHistory); state.refreshNotificationHistory(); button.Text="History cleared"
end,Color3.fromRGB(85,48,62))
state.refreshNotificationHistory()
actionButton("Emergency Cleanup Only",function(button)
    ContextActionService:UnbindAction("LucidFreecamSink")
    state.freecamEnabled=false; releaseFreecamMouse()
    state.rendering3dDisabled=false; pcall(function() RunService:Set3dRenderingEnabled(true) end)
    restoreNoclipCollisions(); destroyPlatform(); removePlayerLight()
    for _,item in ipairs(workspace:GetChildren()) do
        if item.Name:match("^LucidWaypoint_") or item.Name=="LucidFloatPlatform" then item:Destroy() end
    end
    local camera=workspace.CurrentCamera
    local humanoid=LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
    if camera and humanoid then camera.CameraType=Enum.CameraType.Custom; camera.CameraSubject=humanoid end
    button.Text="Cleanup complete"; task.delay(1,function() if button.Parent then button.Text="Emergency Cleanup Only" end end)
end,Color3.fromRGB(95,60,65))

local flyKeys = { W=false, A=false, S=false, D=false, Space=false, LeftControl=false }
track(UserInputService.InputBegan:Connect(function(input, processed)
    if input.KeyCode == Enum.KeyCode.End and not processed then panicReset(); return end
    if not processed and UserInputService:GetFocusedTextBox() == nil
        and os.clock()>=(state.shortcutCaptureUntil or 0) then
        if shortcutKeys["Bat Macro"] and toggleRegistry["Bat Click + Re-equip"]
            and (input.UserInputType==shortcutKeys["Bat Macro"] or (input.UserInputType==Enum.UserInputType.Keyboard
                and input.KeyCode==shortcutKeys["Bat Macro"])) then
            toggleRegistry["Bat Click + Re-equip"](not activeFeatures["Bat Click + Re-equip"])
        elseif input.KeyCode == shortcutKeys.Fly then
            if state.freecamEnabled then setFreecam(false) end
            fireFly()
        elseif input.KeyCode == shortcutKeys.Noclip then fireNoclip()
        elseif input.KeyCode == shortcutKeys["Loop Go To"] and gotoApi.setLoop then
            gotoApi.setLoop(nil,not activeFeatures["Loop Go To (uses player above)"])
        elseif input.KeyCode == shortcutKeys.Freecam then fireFreecam()
        elseif input.KeyCode == shortcutKeys["Unlock Mouse"] and state.fireUnlockMouse then state.fireUnlockMouse()
        elseif input.KeyCode == shortcutKeys["Photo Mode"] and setPhotoModeToggle then
            setPhotoModeToggle(not state.photoModeEnabled)
        elseif input.KeyCode == shortcutKeys["Character Recovery"] and state.setCharacterRecoveryLoop then
            state.setCharacterRecoveryLoop(not state.characterRecoveryLoopEnabled)
        elseif input.KeyCode == shortcutKeys.Migraine then
            triggerMigraineComfort()
            notifyLucid("Migraine Comfort","Emergency lighting preset applied",Color3.fromRGB(105,180,220))
        end
    end
    if flyKeys[input.KeyCode.Name] ~= nil and (not processed or state.freecamEnabled) then
        flyKeys[input.KeyCode.Name]=true
    end
end))
track(UserInputService.InputEnded:Connect(function(input)
    if flyKeys[input.KeyCode.Name] ~= nil then flyKeys[input.KeyCode.Name]=false end
end))

local renderWarningShown = false
track(RunService.RenderStepped:Connect(function(dt)
    -- Keep the v4 render path completely dormant until a camera/movement
    -- feature is explicitly enabled. This avoids permanent per-frame work.
    if not state.flyEnabled and not state.freecamEnabled and not state.fovLocked then return end
    local ok, err = pcall(function()
    local camera=workspace.CurrentCamera
    local direction=Vector3.new(0,0,0)
    if state.freecamEnabled and camera and freecamCFrame then
        local mouseDelta = UserInputService:GetMouseDelta()
        freecamYaw = freecamYaw - mouseDelta.X * 0.0025
        freecamPitch = math.clamp(freecamPitch - mouseDelta.Y * 0.0025, math.rad(-89), math.rad(89))
        freecamCFrame = CFrame.new(freecamCFrame.Position)
            * CFrame.fromOrientation(freecamPitch, freecamYaw, 0)
        camera.CFrame = freecamCFrame
        UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
    end
    if camera then
        direction = direction + camera.CFrame.LookVector*((flyKeys.W and 1 or 0)-(flyKeys.S and 1 or 0))
        direction = direction + camera.CFrame.RightVector*((flyKeys.D and 1 or 0)-(flyKeys.A and 1 or 0))
        direction = direction + Vector3.new(0,1,0)*((flyKeys.Space and 1 or 0)-(flyKeys.LeftControl and 1 or 0))
    end
    if state.flyEnabled then
        local char=LocalPlayer.Character; local root=char and char:FindFirstChild("HumanoidRootPart")
        local h=char and char:FindFirstChildOfClass("Humanoid")
        if root then root.AssemblyLinearVelocity=Vector3.zero; root.CFrame=root.CFrame + direction*state.flySpeed*dt end
        if h then h.PlatformStand=true end
    elseif state.freecamEnabled and camera and freecamCFrame then
        freecamCFrame = freecamCFrame + direction*state.freecamSpeed*dt
        camera.CFrame=freecamCFrame
    end
    if state.fovLocked and camera then camera.FieldOfView=state.fovValue end
    end)
    if not ok and not renderWarningShown then
        renderWarningShown=true
        warn("[Lucid v4 / Render] "..tostring(err))
    end
end))

state.initializeHomeDashboard=function()
    useCategory("Home")
    sectionLabel("Overview",nextOrder())
    local profileSummary=create("TextLabel",{Size=UDim2.new(1,0,0,24),BackgroundColor3=Color3.fromRGB(35,32,48),
        BackgroundTransparency=0.15,BorderSizePixel=0,Text="Profile: default",TextColor3=Color3.fromRGB(215,205,235),
        TextSize=11,Font=Enum.Font.GothamSemibold,TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=nextOrder(),Parent=currentSection})
    local activeSummary=create("TextLabel",{Size=UDim2.new(1,0,0,48),BackgroundColor3=Color3.fromRGB(35,32,48),
        BackgroundTransparency=0.15,BorderSizePixel=0,Text="No optional features enabled",TextWrapped=true,
        TextColor3=Color3.fromRGB(145,205,160),TextSize=10,Font=Enum.Font.Gotham,
        TextXAlignment=Enum.TextXAlignment.Left,TextYAlignment=Enum.TextYAlignment.Top,LayoutOrder=nextOrder(),Parent=currentSection})
    create("UICorner",{CornerRadius=UDim.new(0,6),Parent=profileSummary}); create("UICorner",{CornerRadius=UDim.new(0,6),Parent=activeSummary})
    create("UIPadding",{PaddingLeft=UDim.new(0,8),Parent=profileSummary}); create("UIPadding",{PaddingLeft=UDim.new(0,8),PaddingTop=UDim.new(0,5),Parent=activeSummary})
    sectionLabel("Quick Actions",nextOrder())
    actionButton("Open Favorites",function(button)
        state.mainNavigation.select("Home"); categoryMeta.Home.setOpen(false); categoryMeta.Favorites.setOpen(true)
        button.Text="Favorites opened"
    end)
    actionButton("Apply Migraine Comfort",function(button)
        triggerMigraineComfort(); button.Text="Migraine Comfort applied"
    end,Color3.fromRGB(48,88,105))
    actionButton("Load Selected Profile",function(button) loadNamedProfile(button) end)
    actionButton("Disable All Active Features",function(button)
        if not activeFeatures["Enable Preset Animations"] and toggleRegistry["Enable Preset Animations"] then
            toggleRegistry["Enable Preset Animations"](false,true)
        end
        for name,enabled in pairs(activeFeatures) do
            if enabled and toggleRegistry[name] then pcall(toggleRegistry[name],false) end
        end
        button.Text="Active features disabled"
    end,Color3.fromRGB(115,55,65))
    actionButton("PANIC / Repair Character [End]",function(button)
        panicReset(); button.Text="Character repaired"
    end,Color3.fromRGB(145,50,65))
    create("TextLabel",{Size=UDim2.new(1,0,0,40),BackgroundTransparency=1,
        Text="Tip: use the top navigation to show only related modules. Search still checks every tool.",
        TextWrapped=true,TextColor3=Color3.fromRGB(145,135,165),TextSize=10,Font=Enum.Font.Gotham,
        TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=nextOrder(),Parent=currentSection})
    task.spawn(function()
        while screenGui.Parent do
            local homeVisible=(mainFrame.Visible and state.mainNavigation.active=="Home" and categoryMeta.Home.isOpen())
                or (categoryMeta.Home.dock and categoryMeta.Home.dock.Visible)
            if homeVisible then
                local names={}; for name,enabled in pairs(activeFeatures) do if enabled then table.insert(names,name) end end
                table.sort(names)
                if profileSummary and profileSummary.Parent then
                    local text="Profile: "..tostring(profileNameBox and profileNameBox.Text or "unknown").."  |  Place: "..tostring(game.PlaceId)
                    if profileSummary.Text~=text then profileSummary.Text=text end
                end
                if activeSummary and activeSummary.Parent then
                    local text=#names==0 and "No optional features enabled" or ("ON ("..#names.."): "..table.concat(names,", "))
                    if activeSummary.Text~=text then activeSummary.Text=text end
                end
            end
            task.wait(homeVisible and (state.lowPerformanceMode and 2 or 0.75) or 2)
        end
    end)
end
state.initializeHomeDashboard()

state.initializeCommandConsole=function()
    local console=create("Frame",{Name="LucidCommandConsole",Size=UDim2.new(0,350,0,80),
        AnchorPoint=Vector2.new(0.5,1),Position=UDim2.new(0.5,0,0,-8),
        BackgroundColor3=Color3.fromRGB(10,10,13),BackgroundTransparency=0.04,
        BorderSizePixel=0,Visible=false,ZIndex=170,Parent=state.lucidDock})
    state.commandConsole=console
    create("UICorner",{CornerRadius=UDim.new(0,8),Parent=console})
    create("UIStroke",{Color=state.currentThemePalette and state.currentThemePalette.stroke or Color3.fromRGB(58,58,68),
        Thickness=1,Transparency=0.2,Parent=console})
    local input=styledBox(console,{Size=UDim2.new(1,-84,0,28),Position=UDim2.new(0,7,0,7),
        Text="",PlaceholderText="> type a command...",ClearTextOnFocus=false,ZIndex=171})
    local commandHistory={}
    local commandHistoryIndex=0
    local collapseButton=create("TextButton",{Size=UDim2.new(0,22,0,22),Position=UDim2.new(1,-76,0,10),
        BackgroundColor3=Color3.fromRGB(30,30,36),BorderSizePixel=0,Text="▼",
        TextColor3=Color3.fromRGB(190,190,200),TextSize=9,Font=Enum.Font.GothamBold,
        AutoButtonColor=true,ZIndex=172,Parent=console})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=collapseButton})
    local keyLabel=create("TextLabel",{Size=UDim2.new(0,43,0,28),Position=UDim2.new(1,-50,0,7),
        BackgroundColor3=Color3.fromRGB(30,30,36),BorderSizePixel=0,Text="F6",
        TextColor3=Color3.fromRGB(190,190,200),TextSize=10,Font=Enum.Font.GothamSemibold,
        ZIndex=171,Parent=console})
    create("UICorner",{CornerRadius=UDim.new(0,5),Parent=keyLabel})
    local commandListButton=create("TextButton",{Size=UDim2.new(0,72,0,35),Position=UDim2.new(0,7,0,39),
        BackgroundColor3=Color3.fromRGB(30,30,36),BorderSizePixel=0,Text="Commands",
        TextColor3=Color3.fromRGB(235,235,240),TextSize=10,Font=Enum.Font.GothamSemibold,
        ZIndex=171,Parent=console})
    create("UICorner",{CornerRadius=UDim.new(0,4),Parent=commandListButton})
    local commandHint=create("TextLabel",{Size=UDim2.new(1,-90,0,17),Position=UDim2.new(0,84,0,38),
        BackgroundTransparency=1,Text="Command preview",TextColor3=Color3.fromRGB(235,235,240),
        TextSize=10,Font=Enum.Font.SourceSansSemibold,TextXAlignment=Enum.TextXAlignment.Left,
        TextTruncate=Enum.TextTruncate.AtEnd,ZIndex=171,Parent=console})
    local status=create("TextLabel",{Size=UDim2.new(1,-90,0,17),Position=UDim2.new(0,84,0,56),
        BackgroundTransparency=1,Text="!help for commands",TextColor3=Color3.fromRGB(145,145,158),
        TextSize=10,Font=Enum.Font.SourceSans,TextXAlignment=Enum.TextXAlignment.Left,
        TextTruncate=Enum.TextTruncate.AtEnd,ZIndex=171,Parent=console})
    local browser=create("Frame",{Name="CommandBrowser",Size=UDim2.new(0,330,0,350),
        AnchorPoint=Vector2.new(0.5,1),Position=UDim2.new(0.5,0,0,-88),
        BackgroundColor3=Color3.fromRGB(9,9,12),BackgroundTransparency=0.03,
        BorderSizePixel=0,Visible=false,ZIndex=180,Parent=state.lucidDock})
    create("UICorner",{CornerRadius=UDim.new(0,8),Parent=browser})
    create("UIStroke",{Color=state.currentThemePalette and state.currentThemePalette.stroke or Color3.fromRGB(58,58,68),
        Thickness=1,Transparency=0.15,Parent=browser})
    create("TextLabel",{Size=UDim2.new(1,-42,0,28),Position=UDim2.new(0,10,0,4),BackgroundTransparency=1,
        Text="COMMANDS",TextColor3=Color3.fromRGB(240,240,245),TextSize=11,Font=Enum.Font.GothamBold,
        TextXAlignment=Enum.TextXAlignment.Left,ZIndex=181,Parent=browser})
    local closeBrowser=create("TextButton",{Size=UDim2.new(0,24,0,22),Position=UDim2.new(1,-28,0,6),
        BackgroundColor3=Color3.fromRGB(38,38,45),BorderSizePixel=0,Text="X",TextColor3=Color3.fromRGB(210,210,218),
        TextSize=10,Font=Enum.Font.GothamBold,ZIndex=181,Parent=browser})
    create("UICorner",{CornerRadius=UDim.new(0,4),Parent=closeBrowser})
    local browserSearch=styledBox(browser,{Size=UDim2.new(1,-16,0,28),Position=UDim2.new(0,8,0,34),
        Text="",PlaceholderText="Search commands...",ClearTextOnFocus=false,ZIndex=181})
    local commandList=create("ScrollingFrame",{Size=UDim2.new(1,-16,1,-72),Position=UDim2.new(0,8,0,66),
        BackgroundTransparency=1,BorderSizePixel=0,ScrollBarThickness=3,AutomaticCanvasSize=Enum.AutomaticSize.Y,
        CanvasSize=UDim2.new(),ZIndex=181,Parent=browser})
    create("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,4),Parent=commandList})
    local function normalize(value) return tostring(value or ""):lower():gsub("%b()",""):gsub("[^%w]","") end
    local function isInterfaceRefreshCommand(raw)
        return raw:lower():match("^!?reload%s+lucid%.exe$")~=nil
    end
    local function resolveTabTarget(argument)
        local raw=argument:lower():match("^%s*(.-)%s*$")
        local detachedTab=raw:match("^(.-)%.d$")
        local normalTab=raw:match("^(.-)%.exe$")
        local mode=detachedTab and "detached" or (normalTab and "tab" or nil)
        local name=(detachedTab or normalTab or raw):gsub("%s+"," ")
        local group
        for candidate in pairs(state.mainNavigation.groups) do
            if candidate:lower()==name then group=candidate; break end
        end
        if group and not mode then return group end
        for candidate,meta in pairs(categoryMeta) do
            if candidate:lower()==name then return candidate,meta,mode end
        end
        if mode~="detached" then return group,nil,mode end
    end
    local toggleCommandAliases={
        esp="ESP All",ea="ESP All",headless="Local Headless",hl="Local Headless",noclip="Noclip",antifling="Enable Anti-Fling",airwalk="Enable Air Walk",freeze="Freeze Me",
        hideprompts="Hide Proximity Prompts",jumping="Enable Jumping",doublejump="Double Jump",infjump="Enable Inf. Jump",shiftlock="Enable Shift Lock Option",clicktp="Left Alt + Click TP",
        holdmouse1="Hold Mouse 1",holdmouse2="Hold Mouse 2",autoclick="Enable AutoClick",batmacro="Bat Click + Re-equip",partycomfort="Remove Party Mode Effects",cleanlighting="Clean Lighting (Always)",spawnpoint="Return Where I Died",respawnondeath="Return Where I Died",rod="Return Where I Died",recovery="Character Recovery Loop",
        camerashake="Remove Camera Shake",unlockmouse="Unlock Mouse",photomode="Photo Mode — Clean Freecam",
        isolate="Photo Isolation — Hide Other Players",hideplayers="Hide Named Players",
        comfortlock="Lock Comfort Preset",brighteffects="Disable Bright Effects",
        keepemoting="Keep Emote While Moving",presetanimations="Enable Preset Animations",posehold="Pose Hold",
        resumeemote="Resume Last Emote After Respawn",autoplayemote="Auto-play Last Emote On Join",
        compact="Compact Panel",lowperf="Low Performance Mode",render3d="Disable 3D Rendering",
        backpackorder="Auto-arrange Saved Backpack Order",bananas="Remove Banana Peels",landmines="Remove Landmines",
        bananaesp="Banana Peel ESP (Yellow)",landmineesp="Landmine ESP (Red)",wormesp="Scary Worm ESP (Red 90% Transparent)",
        level1wall="Remove Level 1 Main Walls",towermains="Remove All Tower Mains",
        nc="Noclip",af="Enable Anti-Fling",aw="Enable Air Walk",frz="Freeze Me",ij="Enable Inf. Jump",
        sl="Enable Shift Lock Option",ctp="Left Alt + Click TP",ac="Enable AutoClick",sp="Return Where I Died",
        cr="Character Recovery Loop",rcs="Remove Camera Shake",um="Unlock Mouse",pm="Photo Mode — Clean Freecam",
        iso="Photo Isolation — Hide Other Players",hp="Hide Named Players",cl="Lock Comfort Preset",
        be="Disable Bright Effects",kem="Keep Emote While Moving",pa="Enable Preset Animations",ph="Pose Hold",
        rle="Resume Last Emote After Respawn",ape="Auto-play Last Emote On Join",cp="Compact Panel",
        lp="Low Performance Mode",r3d="Disable 3D Rendering",bo="Auto-arrange Saved Backpack Order",
        rb="Remove Banana Peels",rlm="Remove Landmines",besp="Banana Peel ESP (Yellow)",
        lesp="Landmine ESP (Red)",wesp="Scary Worm ESP (Red 90% Transparent)",
        l1w="Remove Level 1 Main Walls",rtm="Remove All Tower Mains",
    }
    local actionCommandAliases={
        firstperson="First Person",thirdperson="Third Person / Restore",restorelighting="Restore Lighting",
        copyjobid="Copy Job ID",joinjobid="Join Job ID",serverhop="Server Hop",
        exportprofile="Export Profile to Clipboard",importprofile="Import Profile from Text Box",
        deleteprofile="Delete Selected Profile",showwindows="Show All Detached Windows",
        resetwindows="Reset Off-screen Windows",snapwindows="Snap Detached Windows to Edges",
        panic="PANIC / Reset Features [End]",stopall="PANIC / Reset Features [End]",undo="Undo Last Change",refreshbackpack="Refresh Detected Backpack Tools",
        clearbackpack="Clear Backpack Auto-Remove List",savebackpackorder="Save Current Backpack Order",
        copydiagnostics="Copy Diagnostic Report",cleanup="Emergency Cleanup Only",
        fp="First Person",tp="Third Person / Restore",rl="Restore Lighting",cji="Copy Job ID",jji="Join Job ID",
        shp="Server Hop",exp="Export Profile to Clipboard",imp="Import Profile from Text Box",
        dp="Delete Selected Profile",saw="Show All Detached Windows",row="Reset Off-screen Windows",
        snw="Snap Detached Windows to Edges",pn="PANIC / Reset Features [End]",sa="PANIC / Reset Features [End]",un="Undo Last Change",
        rbt="Refresh Detected Backpack Tools",cbt="Clear Backpack Auto-Remove List",
        sbo="Save Current Backpack Order",cdr="Copy Diagnostic Report",ecu="Emergency Cleanup Only",
    }
    local shortCommandAliases={
        hlp="help",op="open",pnl="panel",gt="goto",lg="loopgoto",ulg="unloopgoto",rt="return",
        sy="sync",dsy="desync",sem="stopemote",ssy="stopsync",us="unspec",em="emote",espd="emotespeed",
        ra="reanim",fe="fogend",dx="dex",udx="undex",res="restore",ld="lgdir",gl="getlink",gml="getmobilelink",gls="getlinks",
        cf="camerafollow",ucf="unfixcamera",tgt="target",ut="untarget",rd="respawndelay",svp="saveprofile",ggi="getgameid",
        hs="hitsize",kc="killcount",kcc="killcount",diag="diagnostics",
        jp="jumpheight",jh="jumpheight",ws="walkspeed",
        st="servertime",logs="chatlog",chatlogs="chatlog",noplayers="disableplayercollision",
    }
    local function buildCommandCatalog()
        local catalog={
            {command="!target <player>",description="Lock one player for commands that omit a name"},
            {command="!untarget",description="Clear the reusable player target"},
            {command="!undo",description="Undo the latest reversible Lucid change"},
            {command="!stopall",description="Emergency-stop continuous features and repair the character"},
            {command="!respawnondeath [on|off]",description="Return to the exact death position after respawning"},
            {command="!respawndelay <seconds>",description="Set the delay before returning to the death position"},
            {command="!desync",description="Stop player emote synchronization"},
            {command="!dex",description="Launch Dex++ Explorer"},
            {command="!dex unload",description="Unload Dex++ Explorer"},
            {command="!undex",description="Unload Dex++ Explorer"},
            {command="!hph <player>",description="Add a player to High Priority highlights"},
            {command="!eh <player>",description="Add a player to Exploiter highlights"},
            {command="!lsh",description="Detach the Special highlight list into a window"},
            {command="!lssh",description="Detach the Super Special highlight list into a window"},
            {command="!lhph",description="Detach the High Priority highlight list into a window"},
            {command="!leh",description="Detach the Exploiter highlight list into a window"},
            {command="!rhph <player>",description="Remove a saved player from High Priority highlights (online or offline)"},
            {command="!reh <player>",description="Remove a saved player from Exploiter highlights (online or offline)"},
            {command="!rsh <player>",description="Remove a saved player from Special highlights (online or offline)"},
            {command="!rssh <player>",description="Remove a saved player from Super Special highlights (online or offline)"},
            {command="!hphc <#RRGGBB>",description="Set the High Priority highlight color"},
            {command="!ehc <#RRGGBB>",description="Set the Exploiter highlight color"},
            {command="!emote <animationId> [name]",description="Play an animation by asset ID"},
            {command="!fb [on|off]",description="Toggle Fullbright, or explicitly enable/disable it"},
            {command="!fogend <value>",description="Set and lock the lighting FogEnd"},
            {command="!fov <20-120>",description="Set and lock the camera field of view"},
            {command="!fps <30-1000>",description="Set the client FPS cap"},
            {command="!fullbright <on|off>",description="Use balanced daylight without blown-out whites"},
            {command="!fixcamera <player>",description="Keep your camera aimed at a player"},
            {command="!camerafollow <player>",description="Alias for fixcamera"},
            {command="!goto <player>",description="Teleport to an in-game player"},
            {command="!gto <player>",description="Alias for goto"},
            {command="!getlink",description="Copy a link to the current game server"},
            {command="!getgameid",description="Show and copy this game's PlaceId and UniverseId"},
            {command="!getmobilelink",description="Copy a direct Roblox-app link to this server"},
            {command="!getlinks",description="Copy HTTPS and mobile links to this server"},
            {command="!help",description="Show a compact command summary"},
            {command="!chatlog",description="Open received-chat history (!logs / !chatlogs); search, copy, pause and clear"},
            {command="!chatlog save",description="Save current Chat Log search results as a timestamped TXT file in LucidPanel/ChatLogs"},
            {command="!noplayers [on|off]",description="Disable your collisions with player avatars; keep map collision (not weapon immunity)"},
            {command="!unchatlog",description="Close the Chat Log window; keep recording received messages"},
            {command="!killcount",description="Share this session's confirmed kill count in public chat (!kc / !kcc)"},
            {command="!kcc",description="Send: kill count in this server <count>"},
            {command="!kcpt",description="Send: numero de kills pegas nesse server <count>"},
            {command="!servertime",description="Show your time in this server as HH:MM:SS (!st); no chat announcement"},
            {command="!stc",description="Send in English: I've been on this server for HH:MM:SS"},
            {command="!stpt",description="Send in Portuguese: Estou neste servidor há HH:MM:SS"},
            {command="!diagnostics",description="Toggle the independent Diagnostics window (!diag)"},
            {command="!hitbox <player|all> [size]",description="Add a target or select all; enable configured parts (1-1000 studs)"},
            {command="!hitsize",description="Open all Hit Size options: targets, exclusions, size and parts (!hs)"},
            {command="!unhitbox",description="Disable extension and restore every changed part; keep the session target list"},
            {command="!hide <player>",description="Hide one player's character and name for this session only"},
            {command="!unhide <player>",description="Restore a player hidden with !hide"},
            {command="!jumpheight <value>",description="Set and lock jump height"},
            {command="!jp <num>",description="Set and lock jump height (0–100)"},
            {command="!hh <num>",description="Set hip height (-100–200)"},
            {command="!lgdir <direction>",description="Set Go To/Loop Go To direction, including headsit and snowboard"},
            {command="!loopgoto <player>",description="Continuously follow a player"},
            {command="!migraine",description="Apply Migraine Comfort lighting"},
            {command="!open <section>",description="In chat, use open emotes.exe for a tab or open emotes.d to detach it"},
            {command="!close <section>",description="Use close emotes.exe to collapse a tab or close emotes.d to close its detached window"},
            {command="!pin emotes.d",description="Detach and pin a tab by name, such as emotes.d or waypoints.d"},
            {command="!panel",description="Show or hide the main Lucid panel"},
            {command="!reload lucid.exe",description="Refresh the running Lucid interface"},
            {command="!return",description="Return to the previous teleport position"},
            {command="!restore",description="Recover the local character and restore its camera"},
            {command="!rj",description="Rejoin using the IY-style same-server routine"},
            {command="!save [profile name]",description="Save the current settings to the named profile"},
            {command="!saveprofile <name>",description="Save the current settings to this profile name (!svp also works)"},
            {command="!spin [0.5-25]",description="Spin at adjustable speed, pausing during Shift Lock"},
            {command="!spinsl [0.5-25]",description="Keep spinning even while Shift Lock is active"},
            {command="!unspin",description="Stop either spin mode and restore AutoRotate"},
            {command="!reanim <on|off>",description="Control Local Reanimation for Custom keyframes"},
            {command="!sh <player>",description="Add a player to Special highlights"},
            {command="!shc <#RRGGBB>",description="Set the Special highlight color"},
            {command="!showwaypoints <on|off>",description="Show or hide waypoint markers"},
            {command="!stopemote",description="Stop current emote playback or sync"},
            {command="!stopsync",description="Stop player emote synchronization"},
            {command="!ssh <player>",description="Add a player to Super Special highlights"},
            {command="!sshc <#RRGGBB>",description="Set the Super Special highlight color"},
            {command="!sync <player>",description="Synchronize with a player's current emote"},
            {command="!loademt <player>",description="Load an in-server player's emote library"},
            {command="!emotespeed <num>",description="Set emote playback speed (0–15×)"},
            {command="!espd <num>",description="Short for !emotespeed <num>"},
            {command="!unspec",description="Stop spectating and return the camera to your character"},
            {command="!unloopgoto",description="Disable loop goto"},
            {command="!unfixcamera",description="Stop automatic camera aiming"},
            {command="!walkspeed <value>",description="Set and lock WalkSpeed"},
            {command="!ws <num>",description="Set and lock WalkSpeed (0–500)"},
            {command="!waypoint delete <name>",description="Delete a named waypoint"},
            {command="!waypoint goto <name>",description="Teleport to a named waypoint"},
            {command="!waypoint list",description="List saved waypoints"},
            {command="!copycoords",description="Copy your current X, Y, Z coordinates to the clipboard"},
            {command="!lucid off",description="Unload Lucid and run its cleanup"},
            {command="!steal <name>",description="Copy and apply another player’s movement states"},
            {command="!go <X, Y, Z>",description="Teleport to coordinates pasted from copycoords"},
            {command="!waypoint save <name>",description="Save your current position"},
            {command="!waypoint show <on|off>",description="Control waypoint markers"},
            {command="!wp <name>",description="Save or update a waypoint"},
            {command="!gwp <name>",description="Go to a waypoint"},
            {command="!dwp <name>",description="Delete a waypoint"},
            {command="!lwp",description="List saved waypoints"},
            {command="!swp <on|off>",description="Show or hide waypoint markers"},
        }
        local known={}
        for _,entry in ipairs(catalog) do known[normalize(entry.command:match("^!?([^%s<]+)"))]=true end
        for label in pairs(toggleRegistry) do
            local command=normalize(label)
            if command~="" and not known[command] then
                table.insert(catalog,{command="!"..command.." [on|off]",description="Toggle: "..label}); known[command]=true
            end
        end
        for label in pairs(state.commandActions or {}) do
            local command=normalize(label)
            if command~="" and not known[command] then
                table.insert(catalog,{command="!"..command,description="Action: "..label}); known[command]=true
            end
        end
        for command,label in pairs(toggleCommandAliases) do
            if toggleRegistry[label] and not known[command] then
                table.insert(catalog,{command="!"..command.." [on|off]",description="Toggle: "..label}); known[command]=true
            end
        end
        for command,label in pairs(actionCommandAliases) do
            if state.commandActions and state.commandActions[label] and not known[command] then
                table.insert(catalog,{command="!"..command,description="Action: "..label}); known[command]=true
            end
        end
        for command,target in pairs(shortCommandAliases) do
            if not known[command] then
                table.insert(catalog,{command="!"..command,description="Short for !"..target}); known[command]=true
            end
        end
        if not known.spec then table.insert(catalog,{command="!spec <player>",description="Spectate an in-game player"}); known.spec=true end
        table.sort(catalog,function(a,b) return a.command:lower()<b.command:lower() end)
        return catalog
    end
    local function updateCommandHint()
        local raw=input.Text:match("^%s*(.-)%s*$")
        if raw=="" then
            commandHint.Text="Command preview"; status.Text="!help for commands"
            commandHint.TextColor3=Color3.fromRGB(235,235,240); status.TextColor3=Color3.fromRGB(145,145,158)
            return
        end
        local token=normalize((raw:gsub("^!",""):match("^(%S+)")))
        local exact,prefix=nil,nil
        if token~="" then
            for _,entry in ipairs(buildCommandCatalog()) do
                local entryToken=normalize(entry.command:match("^!?([^%s<]+)"))
                if entryToken==token then exact=entry; break
                elseif not prefix and entryToken:sub(1,#token)==token then prefix=entry end
            end
        end
        local match=exact or prefix
        if match then
            commandHint.Text=match.command; status.Text=match.description
            commandHint.TextColor3=Color3.fromRGB(235,235,240); status.TextColor3=Color3.fromRGB(155,155,168)
        else
            commandHint.Text=raw; status.Text=token=="" and "Start typing a command" or "No matching command"
            commandHint.TextColor3=Color3.fromRGB(205,205,215); status.TextColor3=Color3.fromRGB(215,105,115)
        end
    end
    local function refreshCommandBrowser()
        for _,child in ipairs(commandList:GetChildren()) do if child:IsA("GuiObject") then child:Destroy() end end
        local query=browserSearch.Text:match("^%s*(.-)%s*$"):lower()
        local shown=0
        for _,entry in ipairs(buildCommandCatalog()) do
            if query=="" or entry.command:lower():find(query,1,true) or entry.description:lower():find(query,1,true) then
                shown=shown+1
                local button=create("TextButton",{Size=UDim2.new(1,-4,0,42),BackgroundColor3=Color3.fromRGB(20,20,25),
                    BackgroundTransparency=0.05,BorderSizePixel=0,Text="",LayoutOrder=shown,ZIndex=182,Parent=commandList})
                create("UICorner",{CornerRadius=UDim.new(0,5),Parent=button})
                create("TextLabel",{Size=UDim2.new(1,-12,0,18),Position=UDim2.new(0,7,0,3),BackgroundTransparency=1,
                    Text=entry.command,TextColor3=Color3.fromRGB(240,240,245),TextSize=11,Font=Enum.Font.SourceSansSemibold,
                    TextXAlignment=Enum.TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd,ZIndex=183,Parent=button})
                create("TextLabel",{Size=UDim2.new(1,-12,0,16),Position=UDim2.new(0,7,0,21),BackgroundTransparency=1,
                    Text=entry.description,TextColor3=Color3.fromRGB(155,155,168),TextSize=10,Font=Enum.Font.SourceSans,
                    TextXAlignment=Enum.TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd,ZIndex=183,Parent=button})
                button.MouseButton1Click:Connect(function()
                    input.Text=entry.command:gsub("<[^>]+>",""):gsub("%[[^%]]+%]",""):match("^%s*(.-)%s*$").." "
                    browser.Visible=false; task.defer(function() input:CaptureFocus(); input.CursorPosition=#input.Text+1 end)
                end)
            end
        end
    end
    commandListButton.MouseButton1Click:Connect(function()
        browser.Visible=not browser.Visible
        if browser.Visible then refreshCommandBrowser(); task.defer(function() browserSearch:CaptureFocus() end) end
    end)
    closeBrowser.MouseButton1Click:Connect(function() browser.Visible=false end)
    browserSearch:GetPropertyChangedSignal("Text"):Connect(refreshCommandBrowser)
    input:GetPropertyChangedSignal("Text"):Connect(updateCommandHint)
    local function boolArgument(value,current)
        value=tostring(value or ""):lower()
        if value=="on" or value=="true" or value=="1" or value=="enable" then return true end
        if value=="off" or value=="false" or value=="0" or value=="disable" then return false end
        return not current
    end
    local function finish(ok,message)
        commandHint.Text=ok and "Command complete" or "Command failed"
        commandHint.TextColor3=ok and Color3.fromRGB(105,220,145) or Color3.fromRGB(235,105,115)
        status.Text=tostring(message or (ok and "Command complete" or "Command failed"))
        status.TextColor3=ok and Color3.fromRGB(105,220,145) or Color3.fromRGB(235,105,115)
    end
    local function refreshInterface()
        updatePanelScale()
        state.mainNavigation.apply(true)
        state.refreshNavigationCounts()
        refreshFeatureStatus()
        state.refreshLucidDockVisibility()
        state.refreshLucidDock()
        if state.refreshAssetEmoteFavoriteViews then state.refreshAssetEmoteFavoriteViews() end
        if state.refreshNormalEmoteReverseAccents then state.refreshNormalEmoteReverseAccents() end
        if state.updateEmoteResultsHeight then state.updateEmoteResultsHeight() end
        if state.refreshNotificationHistory then state.refreshNotificationHistory() end
        for _,entry in ipairs(detachableWindows) do state.fitWindowToViewport(entry.window,true) end
    end
    local function addNamedHighlight(api,query,label)
        query=tostring(query or ""):match("^%s*(.-)%s*$"):gsub("^@","")
        if query=="" then finish(false,"Use: !"..label.." <player>"); return end
        local player=state.gotoApi.find(query)
        if not player then finish(false,"Player not found: "..query); return end
        local highlightType=api==state.yellowHighlightApi and "Special"
            or (api==state.pinkHighlightApi and "Super Special"
            or (api==state.blackHighlightApi and "High Priority" or "Exploiter"))
        if state.assignExclusiveHighlight and state.assignExclusiveHighlight(player.Name,highlightType) then
            finish(true,player.Name.." moved to "..highlightType.." highlights")
        else finish(false,"Highlight lists unavailable") end
    end
    local function removeNamedHighlight(api,query,label,highlightType)
        query=tostring(query or ""):match("^%s*(.-)%s*$"):gsub("^@",""):lower()
        if query=="" then finish(false,"Use: !"..label.." <player>"); return end
        if not api.getNames or not api.setNames then finish(false,"Highlight list unavailable"); return end
        local names=api.getNames()
        local selected=nil
        -- Exact saved usernames win; otherwise require a unique match in this list.
        for index,name in ipairs(names) do
            if name:lower()==query then selected=index; break end
        end
        if not selected then
            for index,name in ipairs(names) do
                local player=Players:FindFirstChild(name)
                local matches=name:lower():sub(1,#query)==query
                    or (player and player.DisplayName:lower():sub(1,#query)==query)
                if matches then
                    if selected then finish(false,"Multiple saved players match; use the full username"); return end
                    selected=index
                end
            end
        end
        if not selected then finish(false,"No matching player in "..highlightType.." highlights"); return end
        local removedName=table.remove(names,selected)
        api.setNames(names)
        -- Refresh lower-priority highlights after removing a higher-priority entry.
        if state.yellowHighlightApi.refresh then state.yellowHighlightApi.refresh() end
        if state.pinkHighlightApi.refresh then state.pinkHighlightApi.refresh() end
        if state.blackHighlightApi.refresh then state.blackHighlightApi.refresh() end
        if state.orangeHighlightApi.refresh then state.orangeHighlightApi.refresh() end
        if state.persistHighlightChange then state.persistHighlightChange(removedName,highlightType,true) end
        finish(true,removedName.." removed from "..highlightType.." highlights")
    end
    local function setNamedHighlightColor(api,value,label)
        if api.setColor and api.setColor(value) then
            finish(true,label.." color set to "..tostring(value):upper())
        else
            finish(false,"Use: !"..label:lower().." <#RRGGBB>")
        end
    end
    local function runCommand(text)
        local raw=tostring(text or ""):match("^%s*(.-)%s*$"):gsub("^!","")
        local command,rest=raw:match("^(%S+)%s*(.-)%s*$")
        command=normalize(command)
        command=shortCommandAliases[command] or command
        if command=="" then return end
        if command=="reload" then
            if not isInterfaceRefreshCommand(raw) then finish(false,"Use reload lucid.exe"); return end
            refreshInterface()
            finish(true,"Lucid interface refreshed")
            notifyLucid("Lucid Panel","Interface refreshed",Color3.fromRGB(105,220,145))
            return
        elseif command=="target" then
            if rest=="" then finish(false,"Use: target <player>"); return end
            local ok,name=state.gotoApi.setTarget(rest); finish(ok,ok and ("Target locked: "..name) or name); return
        elseif command=="untarget" then
            state.gotoApi.clearTarget(); finish(true,"Target cleared"); return
        elseif command=="hide" or command=="unhide" then
            if rest=="" then finish(false,"Use: !"..command.." <player>"); return end
            local api=state.photoIsolationSessionApi
            if not api then finish(false,"Photo Isolation unavailable"); return end
            local ok,name=api[command](rest)
            finish(ok,ok and (command=="hide" and ("Hidden for this session: "..name)
                or ("Restored: "..name)) or name)
            return
        elseif command=="save" or command=="saveprofile" then
            local ran,ok,name=pcall(state.saveNamedProfileCommand,rest)
            if not ran then
                warn("[Lucid Panel] Profile save command failed: "..tostring(ok))
                finish(false,"Profile save error: "..tostring(ok))
                notifyLucid("Profile save failed",tostring(ok),Color3.fromRGB(230,90,105))
            else
                local message=ok and ("Profile saved: "..name) or name
                finish(ok,message)
                notifyLucid(ok and "Profile saved" or "Profile save failed",tostring(message),
                    ok and Color3.fromRGB(75,210,120) or Color3.fromRGB(230,90,105))
            end
            return
        elseif command=="servertime" then
            local ok,message=state.serverTimeApi.show(); finish(ok,message); return
        elseif command=="stc" or command=="stpt" then
            local ok,message=state.serverTimeApi.announce(command=="stpt" and "pt" or "en")
            finish(ok,message); return
        elseif command=="killcount" or command=="kcpt" then
            local ok,message=state.announceKillCount(command=="kcpt" and "pt" or "en")
            finish(ok,message); return
        elseif command=="diagnostics" then
            state.toggleDiagnosticsDock(); finish(true,"Diagnostics window toggled"); return
        elseif command=="hitsize" then
            state.openHitboxOptions(); finish(true,"Opened Hit Size options"); return
        elseif command=="hitbox" or command=="unhitbox" then
            local ok,message
            if command=="hitbox" then ok,message=state.hitboxApi.enable(rest)
            else ok,message=state.hitboxApi.disable() end
            finish(ok,message)
            return
        elseif command=="spin" or command=="spinsl" or command=="unspin" then
            local ok,message
            if command=="unspin" then ok,message=state.spinApi.stop()
            else ok,message=state.spinApi.start(command=="spinsl" and "shiftlock" or "normal",rest) end
            finish(ok,message)
            return
        elseif command=="respawndelay" then
            local value=tonumber(rest)
            if not value or value<0 then finish(false,"Use: respawndelay <seconds, 0 or higher>"); return end
            local previous=state.spawnpointDelay
            state.spawnpointDelay=value; spawnDelayBox.Text=tostring(value)
            state.pushUndo("Respawn delay",function()
                state.spawnpointDelay=previous; spawnDelayBox.Text=tostring(previous)
            end)
            notifyLucid("Respawn delay",tostring(previous).."s → "..tostring(value).."s",Color3.fromRGB(75,210,120))
            finish(true,"Respawn delay set to "..tostring(value).." seconds"); return
        elseif command=="getgameid" then
            local ids="PlaceId: "..tostring(game.PlaceId).." | UniverseId: "..tostring(game.GameId)
            if setclipboard then pcall(setclipboard,ids) end
            finish(true,ids); return
        elseif command=="getlink" then
            local link=currentServerJoinLink()
            if not link then finish(false,"Current server link is unavailable"); return end
            if not setclipboard then finish(false,"Clipboard unavailable • Job ID: "..tostring(game.JobId)); return end
            local ok=pcall(setclipboard,link)
            finish(ok,ok and ("Server link copied • Job ID: "..tostring(game.JobId)) or "Could not copy server link")
            return
        elseif command=="getmobilelink" then
            local link=currentMobileServerJoinLink()
            if not link then finish(false,"Current mobile server link is unavailable"); return end
            if not setclipboard then finish(false,"Clipboard unavailable • Job ID: "..tostring(game.JobId)); return end
            local ok=pcall(setclipboard,link)
            finish(ok,ok and ("Mobile app link copied • Job ID: "..tostring(game.JobId)) or "Could not copy mobile link")
            if ok then notifyLucid("Mobile server link copied","Place "..tostring(game.PlaceId).." • Job "..tostring(game.JobId),Color3.fromRGB(55,215,235)) end
            return
        elseif command=="getlinks" then
            local webLink=currentServerJoinLink()
            local mobileLink=currentMobileServerJoinLink()
            if not webLink or not mobileLink then finish(false,"Current server links are unavailable"); return end
            if not setclipboard then finish(false,"Clipboard unavailable • Job ID: "..tostring(game.JobId)); return end
            local ok=pcall(setclipboard,webLink.."\n"..mobileLink)
            finish(ok,ok and ("HTTPS + mobile links copied • Job ID: "..tostring(game.JobId)) or "Could not copy server links")
            if ok then notifyLucid("Both server links copied","HTTPS and Roblox app formats",Color3.fromRGB(55,215,235)) end
            return
        elseif command=="chatlog" or command=="unchatlog" then
            if not state.chatLogApi then finish(false,"Chat Log unavailable"); return end
            if command=="chatlog" and normalize(rest)=="save" then
                local ok,message=state.chatLogApi.save(); finish(ok,message); return
            end
            if command=="unchatlog" then state.chatLogApi.close() else state.chatLogApi.open() end
            finish(true,command=="unchatlog" and "Chat Log closed; recording continues" or "Chat Log opened • received messages only")
            return
        elseif command=="help" or command=="commands" then
            finish(true,"!goto !loopgoto !sync !waypoint !espall !noclip !fly !freecam !walkspeed !fogend …")
            return
        elseif command=="dex" then
            local unloadRequested=normalize(rest)=="unload" or normalize(rest)=="off"
            local actionName=unloadRequested and "Unload Dex++" or "Launch Dex++ Explorer"
            local dexAction=state.commandActions and state.commandActions[actionName]
            if dexAction then dexAction(); finish(true,unloadRequested and "Unloading Dex++ Explorer" or "Launching Dex++ Explorer")
            else finish(false,"Dex++ action unavailable") end
            return
        elseif command=="undex" or command=="unloaddex" then
            local unloadDex=state.commandActions and state.commandActions["Unload Dex++"]
            if unloadDex then unloadDex(); finish(true,"Unloading Dex++ Explorer")
            else finish(false,"Dex++ unload unavailable") end
            return
        elseif command=="close" then
            local target,meta,mode=resolveTabTarget(rest)
            if not target then finish(false,"Unknown tab. Try close emotes.d or close emotes.exe"); return end
            if meta then
                local detached=meta.body.Parent~=meta.wrapper
                if detached or mode~="detached" then meta.setOpen(false) end
                if detached then meta.setDetached(false) end
            elseif state.mainNavigation.active==target then
                mainFrame.Visible=false
            end
            finish(true,mode=="detached" and ("Closed detached "..target) or ("Closed "..target))
            return
        elseif command=="open" or command=="pin" then
            local target,meta,mode=resolveTabTarget(rest)
            if command=="pin" and mode~="detached" then
                finish(false,"Use pin <tab>.d, for example pin emotes.d")
                return
            end
            if not target then finish(false,"Unknown tab. Try open emotes.exe or open emotes.d"); return end
            if mode=="detached" then
                if meta.body.Parent==meta.wrapper then meta.setDetached(true) end
                if command=="pin" then meta.setPinned(true) end
                meta.revealDock()
                finish(true,command=="pin" and ("Pinned "..target) or ("Opened "..target.." detached"))
                return
            elseif meta and meta.body.Parent~=meta.wrapper then
                meta.revealDock()
            else
                mainFrame.Visible=true
                if minimized then
                    minimized=false; content.Visible=true; mainResizeHandle.Visible=true
                    mainFrame.Size=mainExpandedSize; minimizeBtn.Text="-"
                end
                searchBox.Text=""
                state.mainNavigation.select(meta and state.mainNavigation.categoryGroup[target] or target)
                if meta then
                    meta.setOpen(true)
                    task.defer(function()
                        if not meta.header.Parent or not meta.wrapper.Visible then return end
                        local y=meta.header.AbsolutePosition.Y-content.AbsolutePosition.Y+content.CanvasPosition.Y
                        content.CanvasPosition=Vector2.new(0,math.max(0,y))
                    end)
                end
            end
            finish(true,"Opened "..target)
            return
        elseif command=="panel" then mainFrame.Visible=not mainFrame.Visible; finish(true,"Panel "..(mainFrame.Visible and "shown" or "hidden")); return
        elseif command=="goto" or command=="gto" then
            if rest=="" then finish(false,"Use: !"..command.." <player>") else state.gotoApi.go(rest); finish(true,"Going to "..rest) end
            return
        elseif command=="loopgoto" then
            if rest=="" then finish(false,"Use: !loopgoto <player>") else state.gotoApi.setLoop(rest,true); finish(true,"Loop goto: "..rest) end
            return
        elseif command=="lgdir" or command=="loopgotodir" then
            if rest=="" then finish(false,"Use: !lgdir right/left/headsit/snowboard/down/forward/backwards/in"); return end
            local dirMap={right="Right",left="Left",up="Head Sit",headsit="Head Sit",head="Head Sit",sit="Head Sit",snowboard="Snowboard",board="Snowboard",under="Snowboard",down="Down",forward="Forward",forwards="Forward",backwards="Backwards",back="Backwards",behind="Backwards",["in"]="In",inside="In",overlap="In"}
            local dir=dirMap[rest:lower()]
            if not dir then finish(false,"Unknown direction. Use: right, left, headsit, snowboard, down, forward, backwards, in"); return end
            if state.gotoApi.setLoopDirection then state.gotoApi.setLoopDirection(dir) end
            finish(true,"Loop goto direction: "..dir); return
        elseif command=="unloopgoto" or command=="stopgoto" then state.gotoApi.setLoop(nil,false); finish(true,"Loop goto disabled"); return
        elseif command=="return" or command=="returnposition" then state.gotoApi.returnPrevious(); finish(true,"Returned to previous position"); return
        elseif command=="restore" or command=="recover" then
            if state.recoverCharacter then state.recoverCharacter() end
            local stopSpectating=state.commandActions and state.commandActions["Stop Spectating"]
            if stopSpectating then stopSpectating() end
            finish(state.recoverCharacter~=nil,"Character and camera restored"); return
        elseif command=="rj" then finish(true,"Rejoining server..."); task.defer(state.rejoinServer); return
        elseif command=="reanim" or command=="reanimation" then
            local setter=toggleRegistry["Local Reanimation"]
            local desired=boolArgument(rest,state.customReanimationEnabled)
            if setter then
                setter(desired)
                local succeeded=not desired or state.customReanimationEnabled
                finish(succeeded,state.customReanimationStatus or ("Local Reanimation: "..(desired and "ON" or "OFF")))
            else finish(false,"Local Reanimation unavailable") end
            return
        elseif command=="lsh" or command=="lssh" or command=="lhph" or command=="leh" then
            local api=command=="lsh" and state.yellowHighlightApi or (command=="lssh" and state.pinkHighlightApi
                or (command=="lhph" and state.blackHighlightApi or state.orangeHighlightApi))
            if api.openList then api.openList(); finish(true,"Highlight list opened")
            else finish(false,"Highlight list unavailable") end
            return
        elseif command=="rsh" then removeNamedHighlight(state.yellowHighlightApi,rest,"rsh","Special"); return
        elseif command=="rssh" then removeNamedHighlight(state.pinkHighlightApi,rest,"rssh","Super Special"); return
        elseif command=="rhph" then removeNamedHighlight(state.blackHighlightApi,rest,"rhph","High Priority"); return
        elseif command=="reh" then removeNamedHighlight(state.orangeHighlightApi,rest,"reh","Exploiter"); return
        elseif command=="sh" then addNamedHighlight(state.yellowHighlightApi,rest,"sh"); return
        elseif command=="ssh" then addNamedHighlight(state.pinkHighlightApi,rest,"ssh"); return
        elseif command=="hph" then addNamedHighlight(state.blackHighlightApi,rest,"hph"); return
        elseif command=="eh" then addNamedHighlight(state.orangeHighlightApi,rest,"eh"); return
        elseif command=="shc" then setNamedHighlightColor(state.yellowHighlightApi,rest,"SHC"); return
        elseif command=="sshc" then setNamedHighlightColor(state.pinkHighlightApi,rest,"SSHC"); return
        elseif command=="hphc" then setNamedHighlightColor(state.blackHighlightApi,rest,"HPHC"); return
        elseif command=="ehc" then setNamedHighlightColor(state.orangeHighlightApi,rest,"EHC"); return
        elseif command=="emotespeed" then
            local speed=tonumber(rest)
            if not speed or speed~=speed or math.abs(speed)==math.huge then
                finish(false,"Use: !emotespeed <num> (0–15x)"); return
            end
            state.setEmotePlaybackSpeed(speed,true)
            finish(true,"Emote speed: "..tostring(state.emoteSpeed).."x"); return
        elseif command=="loademt" then
            if rest=="" then finish(false,"Use: !loademt <player>"); return end
            local ok,message=state.loadPlayerEmoteLibrary(rest)
            finish(ok,message); return
        elseif command=="sync" then
            if rest=="" then finish(false,"Use: !sync <player>")
            else state.emoteCommandApi.setSyncName(rest); state.emoteCommandApi.beginSync(); finish(true,"Syncing with "..rest) end
            return
        elseif command=="desync" then
            state.emoteCommandApi.stopSync(); finish(true,"Player emote sync stopped"); return
        elseif command=="unspec" then
            local stopSpectating=state.commandActions and state.commandActions["Stop Spectating"]
            if stopSpectating then stopSpectating(); finish(true,"Spectating stopped")
            else finish(false,"Stop Spectating action unavailable") end
            return
        elseif command=="fixcamera" or command=="camerafollow" then
            if rest=="" then finish(false,"Use: !"..command.." <player>"); return end
            local ok,name=state.cameraFollowApi and state.cameraFollowApi.start(rest)
            finish(ok==true,ok and ("Camera following "..tostring(name)) or tostring(name or "Camera follow unavailable"))
            return
        elseif command=="fix" or command=="camera" then
            local operation,query=rest:match("^(%S+)%s+(.+)$")
            local valid=(command=="fix" and normalize(operation)=="camera")
                or (command=="camera" and normalize(operation)=="follow")
            if not valid then finish(false,command=="fix" and "Use: fix camera <player>" or "Use: camera follow <player>"); return end
            local ok,name=state.cameraFollowApi and state.cameraFollowApi.start(query)
            finish(ok==true,ok and ("Camera following "..tostring(name)) or tostring(name or "Camera follow unavailable"))
            return
        elseif command=="unfixcamera" or command=="stopcamera" then
            if state.cameraFollowApi then state.cameraFollowApi.stop(); finish(true,"Camera follow stopped")
            else finish(false,"Camera follow unavailable") end
            return
        elseif command=="spec" or command=="spectate" then
            if rest~="" then state.gotoApi.box.Text=rest end
            local spectate=state.commandActions and state.commandActions["Spectate GoTo Player"]
            if rest=="" then finish(false,"Use: !spec <player>")
            elseif spectate then spectate(); finish(true,"Spectating "..rest)
            else finish(false,"Spectate action unavailable") end
            return
        elseif command=="stopsync" or command=="stopemote" then state.emoteCommandApi.stop(); finish(true,"Emote playback/sync stopped"); return
        elseif command=="emote" then
            local id,name=rest:match("^(%d+)%s*(.*)$")
            if id then state.emoteCommandApi.play(tonumber(id),name~="" and name or ("Emote "..id)); finish(true,"Playing emote "..id)
            else finish(false,"Use: !emote <animationId> [name]") end
            return
        elseif command=="waypoint" or command=="wp" or command=="gwp" or command=="dwp" or command=="lwp" or command=="swp" then
            local operation,name
            if command=="gwp" then operation,name="goto",rest
            elseif command=="dwp" then operation,name="delete",rest
            elseif command=="lwp" then operation,name="list",""
            elseif command=="swp" then operation,name="show",rest
            else
                operation,name=rest:match("^(%S+)%s*(.-)%s*$"); operation=normalize(operation)
                local legacyOperation=operation=="save" or operation=="goto" or operation=="go" or operation=="delete"
                    or operation=="remove" or operation=="list" or operation=="show"
                if command=="wp" and not legacyOperation then operation,name="save",rest end
            end
            if operation=="save" then local ok,msg=state.waypointApi.save(name); finish(ok,msg)
            elseif operation=="goto" or operation=="go" then local ok,msg=state.waypointApi.go(name); finish(ok,msg)
            elseif operation=="delete" or operation=="remove" then local ok,msg=state.waypointApi.delete(name); finish(ok,msg)
            elseif operation=="list" then local names=state.waypointApi.list(); finish(true,#names>0 and table.concat(names,", ") or "No waypoints saved")
            elseif operation=="show" then local setter=toggleRegistry["Show Waypoint Markers"]; if setter then setter(boolArgument(name,activeFeatures["Show Waypoint Markers"])); finish(true,"Waypoint markers updated") end
            else finish(false,"!waypoint save/goto/delete/list/show <name|on|off>") end
            return
        elseif command=="showwaypoints" or command=="waypointmarkers" then
            local setter=toggleRegistry["Show Waypoint Markers"]; setter(boolArgument(rest,activeFeatures["Show Waypoint Markers"])); finish(true,"Waypoint markers updated"); return
        elseif command=="go" then
            local ok,message=state.goToCoordinates(rest)
            finish(ok,message)
            return
        elseif command=="lucid" then
            if normalize(rest)~="off" then finish(false,"Use !lucid off"); return end
            state.unloadLucid()
            return
        elseif command=="steal" then
            if rest=="" then finish(false,"Use steal <name>"); return end
            local ok,message=state.copyAndApplyPlayerStates(rest)
            finish(ok,ok and (message.." • applying") or message)
            return
        elseif command=="copycoords" then
            local ok,message=state.copyCurrentCoordinates()
            finish(ok,message)
            return
        elseif command=="walkspeed" then
            local value=tonumber(rest); if value then state.walkspeedValue=math.clamp(value,0,500); wsBox.Text=tostring(state.walkspeedValue); wsSetLocked(true); finish(true,"WalkSpeed locked at "..state.walkspeedValue) else finish(false,"Use: !ws <num> (0–500)") end; return
        elseif command=="jumpheight" then
            local value=tonumber(rest); if value then state.jumpHeightValue=math.clamp(value,0,100); jhBox.Text=tostring(state.jumpHeightValue); jhSetLocked(true); finish(true,"Jump height locked at "..state.jumpHeightValue) else finish(false,"Use: !jp <num> (0–100)") end; return
        elseif command=="hh" then
            local value=tonumber(rest)
            if not value then finish(false,"Use: !hh <num> (-100–200)"); return end
            setHipHeight(value)
            finish(true,"Hip height set to "..hipBox.Text)
            return
        elseif command=="fov" then
            local value=tonumber(rest); if value then state.fovValue=math.clamp(value,20,120); fovBox.Text=tostring(state.fovValue); toggleRegistry["Lock FOV"](true); finish(true,"FOV locked at "..state.fovValue) else finish(false,"Use: !fov <20-120>") end; return
        elseif command=="fogend" then
            local value=tonumber(rest); if value then state.fogEndValue=math.max(0,value); fogBox.Text=tostring(state.fogEndValue); toggleRegistry["Lock FogEnd"](true); finish(true,"FogEnd locked at "..state.fogEndValue) else finish(false,"Use: !fogend <value>") end; return
        elseif command=="fps" or command=="fpscap" then
            local value=tonumber(rest); if value then state.setFPSCapValue(value); state.setFPSCapEnabled(true); finish(true,"FPS cap set to "..state.fpsCapValue) else finish(false,"Use: !fps <30-1000>") end; return
        elseif command=="fb" or command=="fullbright" then
            local setter=toggleRegistry["Fullbright"]
            local desired=boolArgument(rest,state.fullbrightEnabled)
            if setter then setter(desired); finish(true,"Fullbright: "..(desired and "ON" or "OFF"))
            else finish(false,"Fullbright unavailable") end
            return
        elseif command=="migraine" then triggerMigraineComfort(); finish(true,"Migraine comfort applied"); return end

        local toggleAlias=toggleCommandAliases[command]
        if toggleAlias and toggleRegistry[toggleAlias] then
            local desired=boolArgument(rest,activeFeatures[toggleAlias]); toggleRegistry[toggleAlias](desired)
            finish(true,toggleAlias..": "..(desired and "ON" or "OFF")); return
        end
        local actionAlias=actionCommandAliases[command]
        if actionAlias and state.commandActions and state.commandActions[actionAlias] then
            state.commandActions[actionAlias](); finish(true,actionAlias); return
        end

        for label,setter in pairs(toggleRegistry) do
            if normalize(label)==command then
                local desired=boolArgument(rest,activeFeatures[label]); setter(desired)
                finish(true,label..": "..(desired and "ON" or "OFF")); return
            end
        end
        for label,action in pairs(state.commandActions or {}) do
            if normalize(label)==command then action(); finish(true,label); return end
        end
        finish(false,"Unknown command: !"..command.." | use !help")
    end
    local chatAliases={commands=true,stopgoto=true,returnposition=true,reanimation=true,spectate=true,recover=true,
        wp=true,waypointmarkers=true,fpscap=true,save=true,saveprofile=true}
    for command in pairs(toggleCommandAliases) do chatAliases[command]=true end
    for command in pairs(actionCommandAliases) do chatAliases[command]=true end
    for command in pairs(shortCommandAliases) do chatAliases[command]=true end
    for _,command in ipairs({"gwp","dwp","lwp","swp"}) do chatAliases[command]=true end
    local function isRecognizedChatCommand(text)
        local raw=tostring(text or ""):match("^%s*(.-)%s*$")
        local prefix,first,rest=raw:match("^(!?)(%S+)%s*(.-)$")
        local token=normalize(first)
        if token=="" then return false end
        if token=="reload" then return isInterfaceRefreshCommand(raw) end
        if token=="pin" then
            local target,_,mode=resolveTabTarget(rest)
            return first:lower()=="pin" and target~=nil and mode=="detached"
        end
        local tabCommand=shortCommandAliases[token] or token
        if (tabCommand=="open" or tabCommand=="close") and prefix~="!" then
            local verb=first:lower()
            if verb~="open" and verb~="op" and verb~="close" then return false end
            local target,_,mode=resolveTabTarget(rest)
            return target~=nil and mode~=nil
        end
        if chatAliases[token] then return true end
        for _,entry in ipairs(buildCommandCatalog()) do
            if normalize(entry.command:match("^!?([^%s<]+)"))==token then return true end
        end
        return false
    end
    -- Listen to both legacy and TextChatService outgoing chat. Some games only
    -- fire one path; a short de-duplicator prevents commands running twice.
    local lastChatCommand,lastChatCommandAt="",0
    local function receiveChatCommand(message)
        message=tostring(message or "")
        if not isRecognizedChatCommand(message) then return end
        local now=os.clock()
        if message==lastChatCommand and now-lastChatCommandAt<0.8 then return end
        lastChatCommand,lastChatCommandAt=message,now
        task.defer(runCommand,message)
    end
    track(LocalPlayer.Chatted:Connect(receiveChatCommand))
    local sendingOk,sendingSignal=pcall(function() return TextChatService.SendingMessage end)
    if sendingOk and sendingSignal then
        track(sendingSignal:Connect(function(message)
            receiveChatCommand(message and message.Text or "")
        end))
    end
    state.runLucidCommand=runCommand
    input.InputBegan:Connect(function(event)
        if event.KeyCode==Enum.KeyCode.Up then
            if #commandHistory>0 then
                commandHistoryIndex=math.clamp(commandHistoryIndex+1,1,#commandHistory)
                input.Text=commandHistory[commandHistoryIndex]; input.CursorPosition=#input.Text+1
            end
        elseif event.KeyCode==Enum.KeyCode.Down then
            commandHistoryIndex=math.max(0,commandHistoryIndex-1)
            input.Text=commandHistoryIndex==0 and "" or commandHistory[commandHistoryIndex]
            input.CursorPosition=#input.Text+1
        elseif event.KeyCode==Enum.KeyCode.Tab then
            local prefix=input.Text:match("(%S+)$") or ""
            local before=input.Text:sub(1,#input.Text-#prefix)
            if before:find("%s") and prefix~="" then
                local matches={}
                for _,player in ipairs(Players:GetPlayers()) do
                    if player~=LocalPlayer and (player.Name:lower():sub(1,#prefix)==prefix:lower()
                        or player.DisplayName:lower():sub(1,#prefix)==prefix:lower()) then table.insert(matches,player) end
                end
                table.sort(matches,function(a,b) return a.Name:lower()<b.Name:lower() end)
                if matches[1] then input.Text=before..matches[1].Name; input.CursorPosition=#input.Text+1 end
            end
        end
    end)
    input.FocusLost:Connect(function(enterPressed)
        if not enterPressed then return end
        local text=input.Text
        input.Text=""
        if text:match("%S") then
            if commandHistory[1]~=text then table.insert(commandHistory,1,text) end
            while #commandHistory>30 do table.remove(commandHistory) end
            commandHistoryIndex=0
        end
        -- Enter has already released focus; do not recapture movement keys.
        runCommand(text)
    end)
    state.toggleCommandConsole=function(force)
        local open=force==nil and not console.Visible or force==true
        console.Visible=open and not state.photoModeEnabled
        if console.Visible then
            state.setLucidDockMode("expanded")
            task.defer(function() if console.Visible then input:CaptureFocus() end end)
        else browser.Visible=false; input:ReleaseFocus(); browserSearch:ReleaseFocus() end
        if state.refreshLucidDock then state.refreshLucidDock() end
    end
    local consoleBelow=false
    local consoleSettingsPath="LucidPanel/command_console.json"
    local function positionConsole()
        local dock=state.lucidDock
        local height=screenGui.AbsoluteSize.Y
        local dockHeight=dock.AbsoluteSize.Y
        if height<=0 or dockHeight<=0 then return end
        local scale=dockHeight/dock.Size.Y.Offset
        local top=dock.Position.Y.Scale*height+dock.Position.Y.Offset-dockHeight*dock.AnchorPoint.Y
        local above=math.max(0,top-state.windowSafeTop(screenGui))/scale
        local below=math.max(0,height-top-dockHeight)/scale
        local required=browser.Visible and 446 or 88
        local useBelow=consoleBelow
        local preferred=useBelow and below or above
        local alternate=useBelow and above or below
        if preferred<required and alternate>preferred then useBelow=not useBelow end
        local room=useBelow and below or above
        browser.Size=UDim2.fromOffset(330,math.clamp(room-96,100,350))
        if useBelow then
            console.AnchorPoint=Vector2.new(0.5,0)
            console.Position=UDim2.new(0.5,0,1,8)
            browser.AnchorPoint=Vector2.new(0.5,0)
            browser.Position=UDim2.new(0.5,0,1,96)
        else
            console.AnchorPoint=Vector2.new(0.5,1)
            console.Position=UDim2.new(0.5,0,0,-8)
            browser.AnchorPoint=Vector2.new(0.5,1)
            browser.Position=UDim2.new(0.5,0,0,-88)
        end
        collapseButton.Text=consoleBelow and "▲" or "▼"
    end
    local function setConsoleBelow(below)
        consoleBelow=below==true
        positionConsole()
    end
    for _,property in ipairs({"Position","AbsoluteSize"}) do
        track(state.lucidDock:GetPropertyChangedSignal(property):Connect(positionConsole))
    end
    track(screenGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(positionConsole))
    track(console:GetPropertyChangedSignal("Visible"):Connect(positionConsole))
    track(browser:GetPropertyChangedSignal("Visible"):Connect(positionConsole))
    positionConsole()
    -- Global interface preference: independent of the currently loaded profile.
    if readfile then
        local ok,saved=pcall(function() return HttpService:JSONDecode(readfile(consoleSettingsPath)) end)
        if ok and type(saved)=="table" and type(saved.belowDock)=="boolean" then
            setConsoleBelow(saved.belowDock)
        end
    end
    collapseButton.MouseButton1Click:Connect(function()
        setConsoleBelow(not consoleBelow)
        local saved=false
        if writefile then
            saved=pcall(function()
                if makefolder and (not isfolder or not isfolder("LucidPanel")) then
                    pcall(makefolder,"LucidPanel")
                end
                writefile(consoleSettingsPath,HttpService:JSONEncode({belowDock=consoleBelow}))
            end)
        end
        if not saved then
            notifyLucid("Position changed — not saved","Executor file storage is unavailable or the write failed.",Color3.fromRGB(235,175,70))
        end
    end)
    track(UserInputService.InputBegan:Connect(function(event,processed)
        if event.KeyCode==Enum.KeyCode.F6 and (not processed or UserInputService:GetFocusedTextBox()==input) then state.toggleCommandConsole() end
    end))
end
state.initializeCommandConsole()

do
    local sampler,visibilityConnections=nil,{}
    local lastError
    state.updateDiagnostics=function()
        local ok,text=pcall(function()
            local char=LocalPlayer.Character; local h=char and char:FindFirstChildOfClass("Humanoid")
            local root=char and char:FindFirstChild("HumanoidRootPart")
            local rig=h and h.RigType.Name or "None"
            local humanoidState=h and h:GetState().Name or "None"
            local speed=root and math.floor(root.AssemblyLinearVelocity.Magnitude+0.5) or 0
            local jump="—"
            if h then
                if h.UseJumpPower then
                    jump=string.format("— | JumpPower: %.1f",h.JumpPower)
                    if workspace.Gravity>0 then jump=string.format("~%.2f | JumpPower: %.1f",h.JumpPower^2/(2*workspace.Gravity),h.JumpPower) end
                else
                    jump=string.format("%.2f%s",h.JumpHeight,state.jumpHeightLocked and " (locked)" or "")
                end
                if not h:GetStateEnabled(Enum.HumanoidStateType.Jumping) then jump..=" | Jumping disabled" end
            end
            local activeCount=0; for _,enabled in pairs(activeFeatures) do if enabled then activeCount=activeCount+1 end end
            local detachedCount=0; for _,item in ipairs(detachableWindows) do if item.isDetached() then detachedCount=detachedCount+1 end end
            return string.format("Place: %s | Kills: %d\nRig: %s | State: %s\nWalkSpeed: %s | HipHeight: %s | Velocity: %s\nJump Height: %s\nLucid: %d connections | %d active | %d detached | %s\nActive: %s",
                tostring(game.PlaceId),state.killCounterApi and state.killCounterApi.getCount() or 0,
                rig, humanoidState, h and tostring(h.WalkSpeed) or "-",
                h and string.format("%.2f",h.HipHeight) or "-",speed,jump,#connections,activeCount,detachedCount,
                state.lowPerformanceMode and "LOW PERF" or "NORMAL",statusLabelRef and statusLabelRef.Text or "Anti-AFK")
        end)
        if not ok then
            if lastError~=text then warn("[Lucid / Diagnostics] "..tostring(text)); lastError=text end
            text="Diagnostics temporarily unavailable\n"..tostring(text)
        else lastError=nil end
        if diagnosticsLabel.Text~=text then diagnosticsLabel.Text=text end
    end
    local function syncVisibility()
        local ancestor=diagnosticsLabel
        while ancestor and ancestor:IsA("GuiObject") and ancestor.Visible do ancestor=ancestor.Parent end
        local visible=screenGui.Parent and screenGui.Enabled and ancestor==screenGui
        if not visible then
            if sampler then sampler:Disconnect(); sampler=nil end
            return
        end
        if sampler then return end
        state.updateDiagnostics()
        local elapsed=0
        sampler=RunService.Heartbeat:Connect(function(dt)
            elapsed+=dt
            if elapsed<(state.lowPerformanceMode and 0.5 or 0.2) then return end
            elapsed=0
            state.updateDiagnostics()
        end)
    end
    local function clearVisibilityConnections()
        for _,connection in ipairs(visibilityConnections) do connection:Disconnect() end
        table.clear(visibilityConnections)
    end
    local function bindVisibility()
        clearVisibilityConnections()
        local ancestor=diagnosticsLabel
        while ancestor and ancestor:IsA("GuiObject") do
            table.insert(visibilityConnections,ancestor:GetPropertyChangedSignal("Visible"):Connect(syncVisibility))
            ancestor=ancestor.Parent
        end
        syncVisibility()
    end
    track(diagnosticsLabel.AncestryChanged:Connect(bindVisibility))
    track(screenGui:GetPropertyChangedSignal("Enabled"):Connect(syncVisibility))
    bindVisibility()
    addCleanup(function()
        clearVisibilityConnections()
        if sampler then sampler:Disconnect() end
        state.updateDiagnostics=nil
    end)
end
end

state.toolkitInitializationOk,state.toolkitInitializationError=pcall(initializeV4Toolkit)
if not state.toolkitInitializationOk then
    warn("[Lucid Panel] Toolkit initialization failed: "..tostring(state.toolkitInitializationError))
    useCategory("Home")
    create("TextLabel",{Size=UDim2.new(1,0,0,72),BackgroundColor3=Color3.fromRGB(72,30,42),
        BorderSizePixel=0,Text="Toolkit failed to load:\n"..tostring(state.toolkitInitializationError),
        TextWrapped=true,TextColor3=Color3.fromRGB(255,205,215),TextSize=10,Font=Enum.Font.Code,
        TextXAlignment=Enum.TextXAlignment.Left,TextYAlignment=Enum.TextYAlignment.Top,
        LayoutOrder=nextOrder(),Parent=currentSection})
    notifyLucid("Toolkit failed",tostring(state.toolkitInitializationError),Color3.fromRGB(230,80,100))
end

-- Re-apply settings on respawn
local function onCharacterAdded(char)
    -- Wait for humanoid to load
    local h = char:WaitForChild("Humanoid", 10)
    if not h then return end
    track(h.Died:Connect(function()
        if state.spawnpointEnabled and char==LocalPlayer.Character then
            local deathRoot=char:FindFirstChild("HumanoidRootPart")
            spawnpointCFrame=(deathRoot and deathRoot.CFrame) or state.spawnpointLastAliveCFrame
            state.spawnpointCapturedCharacter=char
        end
    end))
    restoreNoclipCollisions()
    removeStaleFloatPads()
    originalHipHeight = h.HipHeight
    bindWalkSpeedHumanoid(h)

    -- A new root replaces the old anchored instance after respawn.
    if state.freezeEnabled then
        state.freezeRoot = nil
        state.freezeWasAnchored = false
        task.spawn(function()
            local root = char:WaitForChild("HumanoidRootPart", 10)
            if root and char == LocalPlayer.Character and state.freezeEnabled then
                setSelfFrozen(true)
            end
        end)
    end

    -- Re-apply WalkSpeed
    if state.walkspeedLocked then
        h.WalkSpeed = state.walkspeedValue
    end

    -- Re-apply JumpHeight
    if state.jumpHeightLocked then
        h.UseJumpPower = false
        h.JumpHeight = state.jumpHeightValue
    end

    -- Re-apply Max Zoom
    if state.maxZoomLocked then
        LocalPlayer.CameraMaxZoomDistance = state.maxZoomValue
    end

    -- Destroy old air walk platform so it re-initializes at new position
    destroyPlatform()

    -- Recreate IY-style player light on the new character.
    if state.playerLightEnabled then
        task.spawn(function()
            char:WaitForChild("HumanoidRootPart", 10)
            if char == LocalPlayer.Character then applyPlayerLight() end
        end)
    end

    -- Death respawn: restore the CFrame captured when the previous humanoid
    -- died. A few short passes prevent late game spawn logic from overriding it.
    if state.spawnpointEnabled and spawnpointCFrame then
        local savedPosition = spawnpointCFrame
        local savedDelay = state.spawnpointDelay
        task.spawn(function()
            local root = char:WaitForChild("HumanoidRootPart", 10)
            if not root then return end
            task.wait(savedDelay)
            for attempt=1,3 do
                if not (state.spawnpointEnabled and spawnpointCFrame == savedPosition
                    and char == LocalPlayer.Character and root.Parent) then break end
                pcall(function() char:PivotTo(savedPosition) end)
                clearCharacterVelocity(char)
                if attempt<3 then task.wait(0.05) end
            end
        end)
    end
end

track(LocalPlayer.CharacterAdded:Connect(onCharacterAdded))
-- Also apply to current character if already loaded
if LocalPlayer.Character then
    task.spawn(function() onCharacterAdded(LocalPlayer.Character) end)
end

-- Single consolidated Heartbeat for features that genuinely need per-frame
-- enforcement. Death-position respawning is event-driven through Died and
-- CharacterRemoving above; including it here caused needless work at high FPS.
track(RunService.Heartbeat:Connect(function(dt)
    local needsCharacterFrame=state.freezeEnabled or state.antiPushEnabled
        or state.antiFlingEnabled or state.walkspeedLocked or state.jumpHeightLocked
        or state.noclipEnabled or state.airWalkEnabled
    local needsGlobalFrame=state.maxZoomLocked or state.fogEndLocked
    local needsCoordinateRefresh=mainFrame.Visible
    if not needsCharacterFrame and not needsGlobalFrame and not needsCoordinateRefresh then return end

    local char = LocalPlayer.Character
    if not char then
        destroyPlatform()
        return
    end

    local h = char:FindFirstChildOfClass("Humanoid")
    local hrp = char:FindFirstChild("HumanoidRootPart")

    -- InputEnded can be missed when focus changes. Reconcile the bypass with
    -- the physical key each frame so Anti Push cannot stay silently bypassed.
    if state.antiPushEnabled or state.antiFlingEnabled then
        state.physicsBypass=UserInputService:IsKeyDown(Enum.KeyCode.B)
            and UserInputService:GetFocusedTextBox()==nil
    end
    if state.antiPushEnabled and state.antiPushStatusLabel then
        if state.freezeEnabled then
            state.antiPushStatusLabel.Text="Anti Push: paused by Freeze Me"
        elseif not hrp or not h then
            state.antiPushStatusLabel.Text="Anti Push: waiting for character"
        elseif state.physicsBypass then
            state.antiPushStatusLabel.Text="Anti Push: paused (B held)"
        elseif h.SeatPart then
            state.antiPushStatusLabel.Text="Anti Push: paused while seated"
        else
            state.antiPushStatusLabel.Text="Anti Push: protecting"
        end
    end

    -- IY-style freeze enforcement. Some games attempt to unanchor the root.
    if state.freezeEnabled and hrp then
        if state.freezeRoot ~= hrp then
            state.freezeRoot = hrp
            state.freezeWasAnchored = hrp.Anchored
        end
        hrp.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
        hrp.AssemblyAngularVelocity = Vector3.new(0, 0, 0)
        hrp.Anchored = true
        -- Anchored humanoids cannot use AutoRotate. Mirror the camera's flat
        -- yaw while Roblox Shift Lock owns the mouse so facing still changes.
        local camera = workspace.CurrentCamera
        if camera and UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter
            and not state.freecamEnabled then
            local look = camera.CFrame.LookVector
            local flatLook = Vector3.new(look.X, 0, look.Z)
            if flatLook.Magnitude > 0.001 then
                hrp.CFrame = CFrame.lookAt(hrp.Position, hrp.Position + flatLook.Unit)
            end
        end
    end

    -- Movable freeze: reject external horizontal/rotational impulses while
    -- preserving player-directed movement at the humanoid's current speed.
    if state.antiPushEnabled and hrp and h and not state.freezeEnabled and not state.physicsBypass
        and not h.SeatPart then
        hrp.Anchored = false
        hrp.AssemblyAngularVelocity = Vector3.new(0, 0, 0)
        local currentVelocity = hrp.AssemblyLinearVelocity
        local moveDirection = h.MoveDirection
        local intendedSpeed = state.walkspeedLocked and state.walkspeedValue or h.WalkSpeed
        local intendedHorizontal = moveDirection.Magnitude > 0.01 and moveDirection.Unit * intendedSpeed or Vector3.new(0,0,0)
        if state.antiPushStrength=="Light" then
            intendedHorizontal=Vector3.new(currentVelocity.X,0,currentVelocity.Z):Lerp(intendedHorizontal,0.45)
        elseif state.antiPushStrength=="Normal" then
            intendedHorizontal=Vector3.new(currentVelocity.X,0,currentVelocity.Z):Lerp(intendedHorizontal,0.8)
        end
        -- Keep ordinary jump/fall motion. Strict rejects upward/downward tool
        -- impulses much sooner while retaining enough range for normal jumps.
        local vertical
        if state.antiPushStrength=="Strict" then
            local humanoidState=h:GetState()
            if humanoidState==Enum.HumanoidStateType.Jumping
                or humanoidState==Enum.HumanoidStateType.Freefall then
                vertical=math.clamp(currentVelocity.Y,-45,45)
            else
                vertical=math.clamp(currentVelocity.Y,-20,12)
            end
        else
            local verticalLimit=state.antiPushStrength=="Normal" and 85 or 130
            vertical=math.clamp(currentVelocity.Y,-verticalLimit,verticalLimit)
        end
        hrp.AssemblyLinearVelocity = Vector3.new(
            intendedHorizontal.X,
            vertical,
            intendedHorizontal.Z
        )
    end

    -- Anti-fling: suppress impossible momentum without interfering with normal
    -- running, jumping, vehicles, or deliberate teleports.
    if hrp and state.antiFlingEnabled and not state.physicsBypass then
        local linear = hrp.AssemblyLinearVelocity
        local angular = hrp.AssemblyAngularVelocity
        if linear.Magnitude > state.antiFlingLinear then
            hrp.AssemblyLinearVelocity = Vector3.zero
            hrp.AssemblyAngularVelocity = Vector3.zero
        elseif linear.Magnitude > state.antiFlingLinear*0.6 then
            hrp.AssemblyLinearVelocity = linear.Unit * (state.antiFlingLinear*0.6)
        end
        if angular.Magnitude > state.antiFlingAngular then
            hrp.AssemblyAngularVelocity = angular.Unit * state.antiFlingAngular
        end
    end

    -- WalkSpeed lock
    if h and state.walkspeedLocked then
        h.WalkSpeed = state.walkspeedValue
    end

    -- JumpHeight lock
    if h and state.jumpHeightLocked then
        if h.UseJumpPower then h.UseJumpPower=false end
        if math.abs(h.JumpHeight-state.jumpHeightValue)>0.0001 then h.JumpHeight=state.jumpHeightValue end
    end

    -- Max Zoom lock
    if state.maxZoomLocked then
        LocalPlayer.CameraMaxZoomDistance = state.maxZoomValue
    end

    -- Client-side FogEnd lock for games that continuously overwrite Lighting.
    if state.fogEndLocked and not state.wormCleanLightingEnabled and Lighting.FogEnd ~= state.fogEndValue then
        Lighting.FogEnd = state.fogEndValue
    end

    -- Noclip
    enforceNoclip()

    -- Air Walk
    if state.airWalkEnabled and state.airWalkPlatformMode then
        -- The solid-floor mode is updated before physics by repairPlatform.
        -- No root-height/velocity lock here: normal grounding must stay intact.
    elseif state.airWalkEnabled then
        if not hrp or not h then
            destroyPlatform()
        else
            ensurePlatform()
            if airPlatform then
                if not airPlatformY then airPlatformY = hrp.Position.Y + AIR_BASE_OFFSET end
                local verticalDirection = (airEDown and 1 or 0) - (airQDown and 1 or 0)
                if verticalDirection ~= 0 then
                    local verticalStep = verticalDirection * 10 * dt
                    airPlatformY = airPlatformY + verticalStep
                end
                -- Hold the root at a deterministic height. Horizontal Roblox
                -- movement remains untouched, while jump/gravity impulses are
                -- removed instead of being resolved against a physical pad.
                local heldY = airPlatformY - AIR_BASE_OFFSET
                local currentCFrame = hrp.CFrame
                hrp.CFrame = CFrame.new(currentCFrame.Position.X, heldY, currentCFrame.Position.Z)
                    * currentCFrame.Rotation
                local currentVelocity = hrp.AssemblyLinearVelocity
                hrp.AssemblyLinearVelocity = Vector3.new(currentVelocity.X, 0, currentVelocity.Z)
                hrp.AssemblyAngularVelocity = Vector3.new(0, 0, 0)
                airPlatform.CFrame = CFrame.new(hrp.Position.X, airPlatformY, hrp.Position.Z)
            end
        end
    else
        destroyPlatform()
    end

    -- Coordinate labels do not need a physics-frame refresh. Limiting UI text
    -- invalidation substantially reduces layout/render work while moving.
    if needsCoordinateRefresh then state.coordUpdateElapsed=(state.coordUpdateElapsed or 0)+dt end
    if needsCoordinateRefresh and hrp and state.coordUpdateElapsed>=(state.lowPerformanceMode and 0.25 or 0.1) then
        state.coordUpdateElapsed=0
        local pos = hrp.Position
        coordLiveLabel.Text = string.format(
            "X: %.1f   Y: %.1f   Z: %.1f", pos.X, pos.Y, pos.Z
        )
        if not coordBox:IsFocused() and not coordEdited then
            coordBox.Text = string.format("%.2f, %.2f, %.2f", pos.X, pos.Y, pos.Z)
        end
    end
end))

-- Anti-AFK (Idled event + periodic fallback)
track(LocalPlayer.Idled:Connect(function()
    if state.antiAfkEnabled then
        pcall(function()
            VirtualUser:CaptureController()
            VirtualUser:ClickButton2(Vector2.new())
        end)
    end
end))

-- Periodic anti-AFK backup: simulates input every 60s in case Idled doesn't fire
task.spawn(function()
    while screenGui.Parent do
        if state.antiAfkEnabled then
            pcall(function()
                VirtualUser:CaptureController()
                VirtualUser:ClickButton2(Vector2.new())
            end)
        end
        task.wait(60)
    end
end)

-- AutoClick modes. Requested intervals below one frame remain scheduler-limited.
local function hasInteractiveGuiAt(x,y,force)
    if not force and not state.autoclickAvoidGui then return false end
    for _,container in ipairs({LocalPlayer:FindFirstChildOfClass("PlayerGui"),CoreGui}) do
        if container then
            local ok,objects=pcall(function() return container:GetGuiObjectsAtPosition(x,y) end)
            if ok then
                for _,object in ipairs(objects) do
                    if object:IsA("GuiButton") or object:IsA("TextBox") then return true end
                end
            end
        end
    end
    return false
end
state.mouseHoldOverGui=function(x,y) return hasInteractiveGuiAt(x,y,true) end
state.sendAutoMouseClick=function(x,y,useExecutorCursor)
    if useExecutorCursor and type(mouse1click)=="function" then
        local ok=pcall(mouse1click)
        if ok then return true end
    end
    local ok=pcall(function()
        VirtualInputManager:SendMouseButtonEvent(x,y,0,true,game,0)
        VirtualInputManager:SendMouseButtonEvent(x,y,0,false,game,0)
    end)
    if ok then return true end
    return pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:Button1Down(Vector2.new(x,y),workspace.CurrentCamera and workspace.CurrentCamera.CFrame or CFrame.new())
        VirtualUser:Button1Up(Vector2.new(x,y),workspace.CurrentCamera and workspace.CurrentCamera.CFrame or CFrame.new())
    end)
end
task.spawn(function()
    while screenGui.Parent do
        if state.autoclickEnabled and not state.wormBatMacroEnabled and not activeFeatures["Hold Mouse 1"] then
            local mode=state.autoclickMode or "Hybrid"
            if mode=="Tool" or mode=="Hybrid" then
                local character=LocalPlayer.Character
                local tool=character and character:FindFirstChildOfClass("Tool")
                if tool then pcall(function() tool:Activate() end) end
            end
            if mode=="Mouse" or mode=="Hybrid" or mode=="Center" then
                local camera=workspace.CurrentCamera
                if camera then
                    local x,y
                    if mode=="Center" then
                        local viewport=camera.ViewportSize; x,y=viewport.X/2,viewport.Y/2
                    else
                        local pointer=UserInputService:GetMouseLocation(); x,y=pointer.X,pointer.Y
                    end
                    if not hasInteractiveGuiAt(x,y) then state.sendAutoMouseClick(x,y,mode~="Center") end
                end
            end
        end
        -- Stay dormant while disabled instead of waking at the configured
        -- 1 ms active interval for the entire lifetime of the panel.
        task.wait(state.autoclickEnabled and not state.wormBatMacroEnabled and state.autoclickInterval or 0.25)
    end
end)

-- ════════════════════════════════════════════════════════════
--  TOGGLE GUI VISIBILITY — Right-Alt
-- ════════════════════════════════════════════════════════════
track(UserInputService.InputBegan:Connect(function(input, processed)
    if not processed and input.KeyCode == Enum.KeyCode.RightAlt then
        if state.restoreHiddenLucidDock() then return end
        mainFrame.Visible = not mainFrame.Visible
        for _,detachable in ipairs(detachableWindows) do
            if detachable.window and detachable.window.Parent and detachable.isDetached() then
                if detachable.window~=categoryMeta.Diagnostics.dock then
                    detachable.window.Visible=not state.photoModeEnabled and (detachable.isPinned() or mainFrame.Visible)
                end
            end
        end
    end
end))

screenGui.Destroying:Connect(function()
    state.detachedWindowLayout.close()
    state.autoclickEnabled = false
    state.antiAfkEnabled = false
    for _, connection in ipairs(connections) do
        pcall(function() connection:Disconnect() end)
    end
    table.clear(connections)
    for _, callback in ipairs(cleanupActions) do
        pcall(callback)
    end
    table.clear(cleanupActions)
    if sharedEnvironment.__LUCID_PANEL_ACTIVE == instanceToken then
        sharedEnvironment.__LUCID_PANEL_ACTIVE = nil
    end
end)

-- Load the PlaceId-assigned profile only after every category, toggle and
-- detachable window has registered. Loading earlier produced partial configs.
task.defer(state.autoLoadAssignedProfile)

-- Executor-supported teleport persistence. The newly loaded copy queues itself
-- again, so this also works across multi-place teleport chains.
state.queueTeleport = queue_on_teleport
    or queueonteleport
    or (syn and syn.queue_on_teleport)
    or (fluxus and fluxus.queue_on_teleport)
state.teleportBootstrap = string.format(
    "loadstring(game:HttpGet(%q, true))()",
    SCRIPT_URL
)
state.teleportQueueReady = false
if type(state.queueTeleport) == "function" then
    state.teleportQueueReady = pcall(state.queueTeleport, state.teleportBootstrap)
end

if state.teleportQueueReady then
    print("[Lucid Panel v6.0.115] Loaded - teleport auto-execute queued | Right-Alt to toggle")
else
    warn("[Lucid Panel v6.0.115] Loaded, but this executor does not expose queue_on_teleport")
end
