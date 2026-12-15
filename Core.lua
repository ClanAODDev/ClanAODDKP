-- ClanAOD DKP -- WoW Forever. Points only. No gold bidding, ever.
-- Features: attendance+core availability, GM cap, MS/OS/Special, loot interest,
-- permanent loot history+search, full point history w/ reasons, raid planner/
-- signups, bench priority (standby = NO points, +priority; playing resets),
-- roster+alt directory, professions, keys/attunements/readiness,
-- guild sync (addon comms, revisioned ops, chunked snapshot), GM permissions.
local ADDON, PREFIX = "ClanAODDKP", "AODDKP"
local function ReadVersion()
  local getMetadata=(C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  local raw=getMetadata and getMetadata(ADDON,"Version") or ""
  local clean=raw:gsub("^v","")
  if clean:match("^%d+%.%d+") then return clean end
  return "dev" end
local VERSION=ReadVersion()
local footerText=nil
local RED, DARK = {0.72,0.08,0.10}, {0.05,0.05,0.06,0.95}
local db, frame, content, currentTab, activeLoot = nil, nil, nil, "Standings", nil
local searchText, page = "", 1
local defaults = {
  version=2, revision=0, points={}, history={}, lootHistory={}, attendance={},
  roster={}, events={}, interest={}, ops={}, seenOps={},
  config={raid=10,ontime=2,boss=2,firstkill=5,minbid=5,increment=5,cap=200,
    decay=10,officerRank=2,osCostPct=50,specialCostPct=100,benchPriorityGain=1,
    allowTrialBid=true,syncEnabled=true,
    auctionTimeout=20,countdownAnnounce=5,announceStart=true,announceBids=false,
    autoAward=false,multipleAuctions=false,allowMS=true,allowOS=true,allowSpecial=true,
    notifyBid=true,notifyAward=true,notifySignup=false,showMinimap=true,lockWindow=false,
    uiScale=100,profileName="Default"},
  minimap={angle=220},
}
local function Print(m) DEFAULT_CHAT_FRAME:AddMessage("|cffc41e24ClanAOD DKP|r: "..tostring(m)) end
local function Me() return UnitName("player") end
local function CapName(n)
  if type(n)~="string" or n=="" then return nil end
  local base=n:match("^[^%-]+")
  if not base then return nil end
  return base:sub(1,1):upper()..base:sub(2) end
local function Now() return time() end
local function GuildRankOf(name)
  if not IsInGuild() then return nil end
  for i=1,GetNumGuildMembers() do local n,_,r=GetGuildRosterInfo(i)
    if n and CapName(n)==CapName(name) then return r end end
end
local function IsGM() if not IsInGuild() then return true end local _,_,r=GetGuildInfo("player") return r==0 end
local function IsOfficer(name)
  if not IsInGuild() then return true end
  local r
  if name then r=GuildRankOf(name) else r=select(3,GetGuildInfo("player")) end
  if r==nil then return false end
  return r <= (db and db.config.officerRank or 2)
end
local function SenderIsOfficer(sender) return IsInGuild() and IsOfficer(sender) and true or false end
local function SenderIsGM(sender) return IsInGuild() and GuildRankOf(sender)==0 end
-- ---------- serialization (for sync; strings/numbers/bools/tables) ----------
local function esc(s) return (tostring(s):gsub("[%%%z\1-\31|~]",function(c) return string.format("%%%02X",c:byte()) end)) end
local function unesc(s) return (tostring(s):gsub("%%(%x%x)",function(h) return string.char(tonumber(h,16)) end)) end
local encode
encode=function(v) local t=type(v)
  if t=="number" then return "n"..v elseif t=="boolean" then return v and "b1" or "b0"
  elseif t=="string" then return "s"..esc(v) elseif t=="table" then local p={}
    for k,val in pairs(v) do p[#p+1]=encode(k).."~"..encode(val) end
    return "t"..table.concat(p,"|") end return "s" end
local MAX_DECODE_DEPTH,MAX_DECODE_ENTRIES=3,2000
local decode
decode=function(s,depth) depth=depth or 0
  if type(s)~="string" or s=="" or depth>MAX_DECODE_DEPTH then return nil end
  local tag,rest=s:sub(1,1),s:sub(2)
  if tag=="n" then return tonumber(rest) elseif tag=="b" then return rest=="1"
  elseif tag=="s" then return unesc(rest) elseif tag=="t" then local out={}
    if rest=="" then return out end
    local count=0
    for part in (rest.."|"):gmatch("(.-)|") do
      count=count+1
      if count>MAX_DECODE_ENTRIES then return nil end
      local k,v=part:match("^(.-)~(.*)$")
      if k then local dk,dv=decode(k,depth+1),decode(v,depth+1)
        if dk~=nil and dk==dk and dv~=nil then out[dk]=dv end end end
    return out end end
local function Send(msg,channel)
  if not (db and db.config.syncEnabled) then return end
  if C_ChatInfo and C_ChatInfo.SendAddonMessage then
    C_ChatInfo.SendAddonMessage(PREFIX,msg,channel or (IsInGuild() and "GUILD" or "PARTY")) end
end
local opCounter=0
local function NewOp(kind,data)
  opCounter=opCounter+1
  db.revision=(db.revision or 0)+1
  local op={id=Me().."-"..Now().."-"..opCounter.."-"..math.random(100000,999999),
    rev=db.revision,time=Now(),actor=Me(),kind=kind}
  for k,v in pairs(data or {}) do op[k]=v end
  db.seenOps[op.id]=true; table.insert(db.ops,op)
  while #db.ops>1000 do table.remove(db.ops,1) end
  local payload=encode(op)
  if #payload<=240 then Send("OP\t"..payload)
  else -- chunk long ops (e.g. item links)
    local n=math.ceil(#payload/180)
    for i=1,n do Send(string.format("OPC\t%s\t%d\t%d\t%s",op.id,i,n,payload:sub((i-1)*180+1,i*180))) end
  end
  return op
end
local chunks={}
local function IsStr(v,max) return type(v)=="string" and #v<=max end
local function IsNum(v,lo,hi) return type(v)=="number" and v==v and v>=lo and v<=hi end
local function IsName(v) return IsStr(v,24) and v~="" and not v:find("[|%c]") end
local lootKinds={ms=true,os=true,special=true}
local configRanges={raid={0,100},ontime={0,100},boss={0,100},firstkill={0,100},minbid={1,1000},
  increment={1,1000},cap={50,10000},decay={0,100},officerRank={0,9},osCostPct={0,100},
  specialCostPct={0,100},benchPriorityGain={0,10},auctionTimeout={5,300},countdownAnnounce={1,60},uiScale={70,130}}
local configBooleans={allowTrialBid=true,syncEnabled=true,announceStart=true,announceBids=true,
  autoAward=true,multipleAuctions=true,allowMS=true,allowOS=true,allowSpecial=true,notifyBid=true,
  notifyAward=true,notifySignup=true,showMinimap=true,lockWindow=true}
local localConfigKeys={uiScale=true,syncEnabled=true,showMinimap=true,lockWindow=true,notifyBid=true,
  notifyAward=true,notifySignup=true,profileName=true}
local gmConfigKeys={cap=true,officerRank=true}
local function ValidConfigValue(key,value)
  local range=configRanges[key]
  if range then return IsNum(value,range[1],range[2]) end
  if configBooleans[key] then return type(value)=="boolean" end
  return false end
local rosterFields={core="boolean",available="string",main="string",prof1="string",prof2="string",
  prof1Skill="number",prof2Skill="number",keys="string",attunements="string",ready="string"}
local function ValidRosterField(field,value)
  local expected=rosterFields[field]
  if expected==nil or expected~=type(value) then return false end
  if expected=="string" then return #value<=250 end
  if expected=="number" then return IsNum(value,0,1000) end
  return true end
local opValidators={
  adjust=function(o) return IsName(o.name) and IsNum(o.delta,-10000,10000) and (o.reason==nil or IsStr(o.reason,200)) end,
  decay=function(o) return o.pct==nil or IsNum(o.pct,0,100) end,
  config=function(o) return IsStr(o.key,32) and not localConfigKeys[o.key] and ValidConfigValue(o.key,o.value) end,
  lootAward=function(o) return IsStr(o.item,600) and IsName(o.winner) and IsNum(o.cost,0,10000)
    and lootKinds[o.lootKind]==true and (o.raid==nil or IsStr(o.raid,100)) end,
  attendance=function(o) return IsStr(o.raid,100) and IsStr(o.present,2000) and (o.standby==nil or IsStr(o.standby,2000)) end,
  bench=function(o) return IsName(o.name) and (o.action=="standby" or o.action=="played") end,
  eventCreate=function(o) return IsStr(o.eventId,32) and IsStr(o.title,100) and IsStr(o.when,40) end,
  signup=function(o) return IsStr(o.eventId,32) and IsName(o.name) and (o.status=="yes" or o.status=="standby" or o.status=="no") end,
  interest=function(o) return IsName(o.name) and IsStr(o.item,600) and lootKinds[o.lootKind]==true and (o.note==nil or IsStr(o.note,200)) end,
  interestResp=function(o) return IsStr(o.interestId,96) and (o.status=="accepted" or o.status=="declined") end,
  roster=function(o) return IsName(o.name) end,
}
local officerOnlyKinds={adjust=true,lootAward=true,config=true,decay=true,attendance=true,eventCreate=true,interestResp=true}
local function OpAuthorized(op,sender)
  local officer=SenderIsOfficer(sender)
  if officerOnlyKinds[op.kind] then
    if not officer then return false end
    if op.kind=="config" and gmConfigKeys[op.key] then return SenderIsGM(sender) and true or false end
    return true end
  if officer then return true end
  local own=CapName(op.name)==CapName(sender)
  if op.kind=="bench" then return own and op.action=="standby" end
  if op.kind=="roster" then return own and op.core==nil end
  if op.kind=="signup" or op.kind=="interest" then return own end
  return false end
local function SanitizeOp(raw)
  if type(raw)~="table" then return nil end
  local op={}
  for key,value in pairs(raw) do
    local vt=type(value)
    if type(key)=="string" and #key<=32
       and ((vt=="number" and value==value) or vt=="boolean" or (vt=="string" and #value<=2000)) then op[key]=value end end
  return op end
local function ApplyOp(op,remote,sender)
  if type(op)~="table" or op.id==nil then return false end
  if remote then
    op=SanitizeOp(op)
    if not op or not IsStr(op.id,96) or not IsStr(op.kind,32) or db.seenOps[op.id] then return false end
    local validate=opValidators[op.kind]
    if not sender or not validate or not validate(op) or not OpAuthorized(op,sender) then return false end
    local officer=SenderIsOfficer(sender)
    if not officer or not IsName(op.actor) then op.actor=CapName(sender) end
    if not IsNum(op.time,0,2147483647) then op.time=Now() end
    db.seenOps[op.id]=true; table.insert(db.ops,op)
    while #db.ops>1000 do table.remove(db.ops,1) end
    if officer and IsNum(op.rev,0,2147483647) and op.rev>(db.revision or 0) then db.revision=op.rev end
  end
  local k=op.kind
  if k=="adjust" then local name=CapName(op.name); if name then
      local bal=math.max(0,math.min(db.config.cap,(db.points[name] or 0)+(op.delta or 0)))
      db.points[name]=bal
      table.insert(db.history,1,{time=op.time,name=name,delta=op.delta,reason=op.reason or "",by=op.actor,balance=bal}) end
  elseif k=="decay" then for name,bal in pairs(db.points) do
      db.points[name]=math.floor(bal*(100-(op.pct or db.config.decay))/100) end
    table.insert(db.history,1,{time=op.time,name="-",delta=0,reason="Decay "..(op.pct or db.config.decay).."%",by=op.actor})
  elseif k=="config" then if type(op.key)=="string" and ValidConfigValue(op.key,op.value) then db.config[op.key]=op.value end
  elseif k=="lootAward" then table.insert(db.lootHistory,1,{time=op.time,item=op.item,winner=op.winner,
      cost=op.cost,kind=op.lootKind,raid=op.raid or "",by=op.actor})
  elseif k=="attendance" then table.insert(db.attendance,1,{time=op.time,raid=op.raid,present=op.present,standby=op.standby,by=op.actor})
  elseif k=="bench" then local r=db.roster[CapName(op.name) or ""]; if r then
      if op.action=="standby" then r.benchPriority=(r.benchPriority or 0)+(db.config.benchPriorityGain or 1)
        r.standbyCount=(r.standbyCount or 0)+1
      elseif op.action=="played" then r.benchPriority=0 end end
  elseif k=="eventCreate" then db.events[op.eventId]={id=op.eventId,title=op.title,when=op.when,
      raid=op.raid,signups={},createdBy=op.actor}
  elseif k=="signup" then local e=db.events[op.eventId]; if e then e.signups[CapName(op.name) or op.name]=op.status end
  elseif k=="interest" then table.insert(db.interest,1,{id=op.id,time=op.time,name=op.name,item=op.item,
      kind=op.lootKind,note=op.note or "",status="pending"})
    while #db.interest>500 do table.remove(db.interest) end
  elseif k=="interestResp" then for _,it in ipairs(db.interest) do if it.id==op.interestId then it.status=op.status end end
  elseif k=="roster" then local name=CapName(op.name); if name then db.roster[name]=db.roster[name] or {}
      for f,v in pairs(op) do if ValidRosterField(f,v) then db.roster[name][f]=v end end end
  end
  if frame and frame:IsShown() then ClanAODDKP_Refresh() end
  return true
end
local function Mutate(kind,data) local op=NewOp(kind,data); ApplyOp(op,false); return op end
local function Adjust(name,delta,reason)
  name=CapName(name); if not name then return end
  if not reason or reason=="" then Print("A reason is required for every point change.") return end
  Mutate("adjust",{name=name,delta=delta,reason=reason})
  Print(string.format("%s %+d DKP (%s) -> %d",name,delta,reason,db.points[name] or 0))
end
local function EnsureRoster(name) name=CapName(name); if not name then return nil end
  db.roster[name]=db.roster[name] or {benchPriority=0,standbyCount=0,core=false,available="unknown"}
  return db.roster[name] end
local function ImportGuildRoster()
  if not IsInGuild() then return 0 end local n=0
  for i=1,GetNumGuildMembers() do local name,rank,rankIdx,level,class=GetGuildRosterInfo(i)
    if name then local r=EnsureRoster(name); r.rank=rank; r.rankIndex=rankIdx; r.level=level; r.class=class; n=n+1 end end
  return n
end
local function SortedStandings(filter)
  local list={} for name,bal in pairs(db.points) do
    if not filter or filter=="" or name:lower():find(filter:lower(),1,true) then
      local r=db.roster[name] or {}
      list[#list+1]={name=name,bal=bal,class=r.class,main=r.main,core=r.core,bench=r.benchPriority or 0} end end
  table.sort(list,function(a,b) if a.bal==b.bal then return a.name<b.name end return a.bal>b.bal end)
  return list
end
-- ---------- snapshot sync (flat sections, chunked; last snapshot wins per section) ----------
local snapBuf={}
local function SendSnapshot(target)
  -- Sections: points/history counts only as flat maps; full history via ops replay.
  local sections={points=db.points,config=db.config}
  for sec,data in pairs(sections) do local payload=encode(data); local n=math.ceil(#payload/170)
    for i=1,n do Send(string.format("SNAP\t%s\t%d\t%d\t%d\t%s",sec,db.revision,i,n,payload:sub((i-1)*170+1,i*170)),
      target and "WHISPER" or nil) end end
end
local HandleSlash -- forward declaration for UI controls
-- ---------- item links (v0.5: shift-click insertion + clickable links) ----------
local focusedEdit, lastLinkEdit, lastInsertLink, lastInsertAt = nil, nil, nil, 0
local function ExtractItemLink(text)
  if not text then return nil end
  return text:match("(|c%x+|Hitem:.-|h%[.-%]|h|r)") or text:match("(|Hitem:.-|h%[.-%]|h)") end
local function LinkTarget()
  if focusedEdit and focusedEdit.aodAcceptLink then return focusedEdit end
  -- Bag clicks can drop edit focus; fall back to the last link box while
  -- our window is open, unless the player is actively typing in chat.
  local chatActive = ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow()
  if not chatActive and frame and frame:IsShown() and lastLinkEdit
     and lastLinkEdit:IsShown() then return lastLinkEdit end
  return nil end
local function InsertLinkIntoAddon(link)
  if not link or link=="" then return false end
  local box=LinkTarget(); if not box then return false end
  local now=(GetTime and GetTime()) or time()
  if link==lastInsertLink and (now-lastInsertAt)<0.25 then return true end -- dedupe double hooks
  lastInsertLink,lastInsertAt=link,now
  if box.Insert then box:Insert(link) else box:SetText((box:GetText() or "")..link) end
  if box.SetFocus then box:SetFocus() end
  return true end
-- WoW shift-click paths: bags/loot call HandleModifiedItemClick, which calls
-- ChatEdit_InsertLink (older) or ChatFrameUtil.InsertLink (modern). The stock
-- versions only insert into an active *chat* box, so wrap them: if one of our
-- link boxes is the target, insert there and stop; otherwise original behaviour.
local origChatEditInsertLink = ChatEdit_InsertLink
if origChatEditInsertLink then
  pcall(function() ChatEdit_InsertLink=function(link)
    if InsertLinkIntoAddon(link) then return true end
    return origChatEditInsertLink(link) end end)
end
if ChatFrameUtil and ChatFrameUtil.InsertLink then
  local origUtilInsertLink=ChatFrameUtil.InsertLink
  pcall(function() ChatFrameUtil.InsertLink=function(link,...)
    if InsertLinkIntoAddon(link) then return true end
    return origUtilInsertLink(link,...) end end)
end
-- Some item buttons check for an active chat window before ever calling the
-- insert functions; HandleModifiedItemClick is still called, so post-hook it.
if hooksecurefunc and HandleModifiedItemClick then
  pcall(hooksecurefunc,"HandleModifiedItemClick",function(link)
    if link and (not IsShiftKeyDown or IsShiftKeyDown()) then InsertLinkIntoAddon(link) end end)
end
-- ---------- UI (v0.3: opaque panel, real controls, scrollable tables) ----------
local CLASS_COLORS={Warrior={0.78,0.61,0.43},Paladin={0.96,0.55,0.73},Hunter={0.67,0.83,0.45},
  Rogue={1.00,0.96,0.41},Priest={1,1,1},Shaman={0.00,0.44,0.87},Mage={0.25,0.78,0.92},
  Warlock={0.53,0.53,0.93},Druid={1.00,0.49,0.04},DeathKnight={0.77,0.12,0.23}}
local WHITE="Interface\\Buttons\\WHITE8X8"
local tabButtons={}
local bidKind="ms"
local function Solid(f,r,g,b,a) local t=f:CreateTexture(nil,"BACKGROUND"); t:SetAllPoints(f)
  t:SetTexture(WHITE); t:SetVertexColor(r,g,b,a or 1); return t end
local function MakeLabel(p,text,size,r,g,b)
  local fs=p:CreateFontString(nil,"OVERLAY","GameFontNormal")
  fs:SetFont("Fonts\\FRIZQT__.TTF",size or 12,"")
  fs:SetText(text or ""); fs:SetTextColor(r or 0.93,g or 0.91,b or 0.87,1)
  fs:SetJustifyH("LEFT"); fs:SetWordWrap(false); return fs end
local function Place(fs,p,x,y,w) fs:SetPoint("TOPLEFT",p,"TOPLEFT",x,y)
  if w then fs:SetWidth(w) end return fs end
local function MakeButton(p,text,w,h,primary)
  local b=CreateFrame("Button",nil,p); b:SetSize(w or 90,h or 24)
  local bg=Solid(b,primary and 0.62 or 0.16,primary and 0.07 or 0.16,primary and 0.09 or 0.18,1)
  b.bg=bg
  local edge=b:CreateTexture(nil,"BORDER"); edge:SetTexture(WHITE)
  edge:SetPoint("TOPLEFT",0,0); edge:SetPoint("TOPRIGHT",0,0); edge:SetHeight(1)
  edge:SetVertexColor(0.85,0.20,0.22,1)
  local fs=MakeLabel(b,text,12,1,0.88,0.35); fs:SetAllPoints(b); fs:SetJustifyH("CENTER")
  b.label=fs
  b:SetScript("OnEnter",function(self) self.bg:SetVertexColor(0.78,0.10,0.13,1) end)
  b:SetScript("OnLeave",function(self) if self.active then self.bg:SetVertexColor(0.72,0.08,0.10,1)
    else self.bg:SetVertexColor(primary and 0.62 or 0.16,primary and 0.07 or 0.16,primary and 0.09 or 0.18,1) end end)
  return b end
local function MakeEdit(p,w,text,acceptLink)
  local e=CreateFrame("EditBox",nil,p,"InputBoxTemplate"); e:SetSize(w or 140,22)
  e:SetAutoFocus(false); e:SetText(text or ""); e:SetCursorPosition(0)
  if e.SetMaxLetters then e:SetMaxLetters(512) end -- full item links are long
  e.aodAcceptLink=acceptLink and true or false
  e:SetScript("OnEditFocusGained",function(self)
    focusedEdit=self; if self.aodAcceptLink then lastLinkEdit=self end end)
  e:SetScript("OnEditFocusLost",function(self)
    if focusedEdit==self then focusedEdit=nil end end)
  local bg=Solid(e,0.02,0.02,0.03,1); bg:SetDrawLayer("BACKGROUND",-1)
  return e end
-- Clickable item link: hover = tooltip, shift-click = insert into link box/chat.
local function MakeItemLink(p,item,x,y,w,size)
  local link=ExtractItemLink(item)
  local b=CreateFrame("Button",nil,p); b:SetPoint("TOPLEFT",p,"TOPLEFT",x,y)
  b:SetSize(w or 250,(size or 13)+7)
  local fs=MakeLabel(b,link or item or "",size or 13,1,0.85,0.40)
  fs:SetPoint("LEFT",b,"LEFT",0,0); fs:SetWidth(w or 250)
  if link then
    b:SetScript("OnEnter",function(self)
      GameTooltip:SetOwner(self,"ANCHOR_RIGHT")
      GameTooltip:SetHyperlink(link); GameTooltip:Show() end)
    b:SetScript("OnLeave",function() GameTooltip:Hide() end)
    b:SetScript("OnClick",function()
      if IsShiftKeyDown and IsShiftKeyDown() then
        if not InsertLinkIntoAddon(link) and origChatEditInsertLink then
          origChatEditInsertLink(link) end
      else GameTooltip:SetOwner(b,"ANCHOR_RIGHT")
        GameTooltip:SetHyperlink(link); GameTooltip:Show() end end)
  end
  return b end

-- v0.4 GDKPd-style helpers: inset groups, checkboxes, sliders
local GOLD={1,0.82,0.10}
local function Inset(p,x,y,w,h,title)
  local f=CreateFrame("Frame",nil,p,"BackdropTemplate")
  f:SetPoint("TOPLEFT",p,"TOPLEFT",x,y); f:SetSize(w,h)
  f:SetBackdrop({bgFile=WHITE,edgeFile="Interface\\Tooltips\\UI-Tooltip-Border",
    tile=false,edgeSize=12,insets={left=3,right=3,top=3,bottom=3}})
  f:SetBackdropColor(0.07,0.07,0.08,1); f:SetBackdropBorderColor(0.45,0.45,0.48,1)
  if title then Place(MakeLabel(f,title,13,GOLD[1],GOLD[2],GOLD[3]),f,10,-8,w-20) end
  return f end
local function Checkbox(p,x,y,label,key,onChange)
  local cb=CreateFrame("CheckButton",nil,p,"UICheckButtonTemplate")
  cb:SetSize(24,24); cb:SetPoint("TOPLEFT",p,"TOPLEFT",x,y)
  cb:SetChecked(db.config[key] and true or false)
  local fs=MakeLabel(p,label,12,0.93,0.91,0.87); Place(fs,p,x+28,y-5,520)
  cb:SetScript("OnClick",function(self)
    local v=self:GetChecked() and true or false
    -- local-only keys don't need officer sync
    local localOnly={showMinimap=true,lockWindow=true,notifyBid=true,notifyAward=true,notifySignup=true}
    if localOnly[key] then db.config[key]=v
    else HandleSlash("set "..key.." "..tostring(v)) end
    if onChange then onChange(v) end
    ClanAODDKP_Refresh() end)
  return cb end
-- Slider with gold heading, min/max labels, value box (reference layout)
local function SliderControl(p,x,y,w,label,key,minV,maxV,step,fmt)
  local title=MakeLabel(p,label,12,GOLD[1],GOLD[2],GOLD[3])
  Place(title,p,x,y,w); title:SetJustifyH("CENTER")
  local sl=CreateFrame("Slider",nil,p,"OptionsSliderTemplate")
  sl:SetPoint("TOPLEFT",p,"TOPLEFT",x,y-20); sl:SetWidth(w); sl:SetHeight(16)
  sl:SetMinMaxValues(minV,maxV); sl:SetValueStep(step or 1); sl:SetObeyStepOnDrag(true)
  sl:SetValue(db.config[key] or minV)
  if sl.Low then sl.Low:SetText(tostring(minV)) end
  if sl.High then sl.High:SetText(tostring(maxV)) end
  if sl.Text then sl.Text:SetText("") end
  local box=MakeEdit(p,64,tostring(db.config[key] or minV))
  box:SetPoint("TOP",sl,"BOTTOM",0,-2); box:SetJustifyH("CENTER")
  local function commit(v)
    v=math.max(minV,math.min(maxV,math.floor(v+0.5)))
    box:SetText(tostring(v))
    if v~=(db.config[key] or 0) then HandleSlash("set "..key.." "..v) end end
  sl:SetScript("OnValueChanged",function(self,v) box:SetText(tostring(math.floor(v+0.5))) end)
  sl:SetScript("OnMouseUp",function(self) commit(self:GetValue()) end)
  box:SetScript("OnEnterPressed",function(self) commit(tonumber(self:GetText()) or minV); self:ClearFocus() end)
  return sl end

local function ClearContent()
  focusedEdit,lastLinkEdit=nil,nil
  for _,c in ipairs({content:GetChildren()}) do c:Hide(); c:SetParent(nil) end
  for _,r in ipairs({content:GetRegions()}) do r:Hide() end end
-- Scrollable list area inside content; returns child frame + width. Caller sets child height.
local function ScrollArea(topOffset)
  local sf=CreateFrame("ScrollFrame",nil,content,"UIPanelScrollFrameTemplate")
  sf:SetPoint("TOPLEFT",6,-(topOffset or 6)); sf:SetPoint("BOTTOMRIGHT",-22,6)
  local child=CreateFrame("Frame",nil,sf); child:SetSize(634,10); sf:SetScrollChild(child)
  child.aodScroll=sf
  return child,634 end
local function Row(p,y,h,alt)
  local r=CreateFrame("Frame",nil,p); r:SetPoint("TOPLEFT",0,y); r:SetPoint("TOPRIGHT",0,y)
  r:SetHeight(h or 22)
  if alt then Solid(r,0.115,0.115,0.135,1) else Solid(r,0.075,0.075,0.09,1) end
  return r end
local function SectionTitle(p,y,text)
  local fs=MakeLabel(p,text,13,1,0.55,0.50); Place(fs,p,8,y,620)
  local line=p:CreateTexture(nil,"ARTWORK"); line:SetTexture(WHITE)
  line:SetPoint("TOPLEFT",p,"TOPLEFT",8,y-18); line:SetSize(618,1)
  line:SetVertexColor(0.45,0.10,0.12,0.8); return y-30 end
local function EmptyState(p,y,title,sub)
  local t=MakeLabel(p,title,15,0.85,0.85,0.85); Place(t,p,8,y-18,618); t:SetJustifyH("CENTER")
  if sub then local s2=MakeLabel(p,sub,12,0.62,0.62,0.62); Place(s2,p,8,y-42,618); s2:SetJustifyH("CENTER") end
  return y-72 end
local function SearchBar(onSearch)
  local lbl=MakeLabel(content,"Search:",12); Place(lbl,content,10,-12)
  local e=MakeEdit(content,240,searchText); e:SetPoint("TOPLEFT",content,"TOPLEFT",64,-8)
  local b=MakeButton(content,"Search",76,22,true); b:SetPoint("TOPLEFT",content,"TOPLEFT",312,-8)
  b:SetScript("OnClick",function() searchText=e:GetText() or ""; ClanAODDKP_Refresh() end)
  e:SetScript("OnEnterPressed",function(self) searchText=self:GetText() or ""; ClanAODDKP_Refresh() end)
  local c=MakeButton(content,"Clear",76,22,false); c:SetPoint("TOPLEFT",content,"TOPLEFT",394,-8)
  c:SetScript("OnClick",function() searchText=""; ClanAODDKP_Refresh() end)
  if onSearch then onSearch() end
  return 42 end

local function ShowStandings()
  local top=SearchBar()
  local hdr=Row(content,-top,26,false); Solid(hdr,0.32,0.05,0.07,1)
  local accent=hdr:CreateTexture(nil,"ARTWORK"); accent:SetTexture(WHITE)
  accent:SetPoint("BOTTOMLEFT",hdr,"BOTTOMLEFT",0,0); accent:SetPoint("BOTTOMRIGHT",hdr,"BOTTOMRIGHT",0,0)
  accent:SetHeight(2); accent:SetVertexColor(0.85,0.20,0.22,1)
  local cols={{12,"#",32,"LEFT"},{52,"NAME",196,"LEFT"},{256,"CLASS",112,"LEFT"},{376,"CORE",64,"CENTER"},{448,"BENCH",72,"CENTER"},{528,"DKP",92,"RIGHT"}}
  for _,c in ipairs(cols) do local fs=MakeLabel(hdr,c[2],11,1,0.82,0.35); Place(fs,hdr,c[1],-6,c[3]); fs:SetJustifyH(c[4]) end
  local child=ScrollArea(top+30); local y=0; local list=SortedStandings(searchText)
  if #list==0 then
    if searchText~="" then EmptyState(child,0,"No matches for \""..searchText.."\"","Clear the search to see all standings.")
    else EmptyState(child,0,"No standings yet","Officers award points from Admin / Award. Your balance will appear here.") end
    child:SetHeight(110); return end
  for i,r in ipairs(list) do
    local row=Row(child,y,26,i%2==0)
    if r.name==Me() then Solid(row,0.28,0.08,0.10,1)
      local bar=row:CreateTexture(nil,"ARTWORK"); bar:SetTexture(WHITE)
      bar:SetPoint("TOPLEFT",row,"TOPLEFT",0,0); bar:SetPoint("BOTTOMLEFT",row,"BOTTOMLEFT",0,0)
      bar:SetWidth(3); bar:SetVertexColor(0.95,0.25,0.28,1) end
    local cc=CLASS_COLORS[r.class or ""] or {0.93,0.91,0.87}
    local rank=MakeLabel(row,tostring(i),12,0.65,0.65,0.65); Place(rank,row,12,-6,32)
    Place(MakeLabel(row,r.name..(r.main and "  (alt of "..r.main..")" or ""),13,cc[1],cc[2],cc[3]),row,52,-6,196)
    if r.class and r.class~="" then
      local dot=row:CreateTexture(nil,"ARTWORK"); dot:SetTexture(WHITE)
      dot:SetPoint("TOPLEFT",row,"TOPLEFT",256,-10); dot:SetSize(8,8); dot:SetVertexColor(cc[1],cc[2],cc[3],1)
      Place(MakeLabel(row,r.class,12,cc[1],cc[2],cc[3]),row,270,-6,98) end
    if r.core then
      local badge=CreateFrame("Frame",nil,row); badge:SetSize(44,16)
      badge:SetPoint("TOPLEFT",row,"TOPLEFT",386,-5); Solid(badge,0.55,0.38,0.05,1)
      local bt=MakeLabel(badge,"CORE",10,1,0.92,0.55); bt:SetAllPoints(badge); bt:SetJustifyH("CENTER") end
    local bench=MakeLabel(row,(r.bench or 0)>0 and tostring(r.bench) or "",12,0.85,0.85,0.85)
    Place(bench,row,448,-6,72); bench:SetJustifyH("CENTER")
    local pts=MakeLabel(row,tostring(r.bal),14,1,0.85,0.40); Place(pts,row,528,-5,92); pts:SetJustifyH("RIGHT")
    y=y-28 end
  child:SetHeight(math.max(10,-y)) end

local function ShowLoot()
  local y=-10
  local panel=CreateFrame("Frame",nil,content); panel:SetPoint("TOPLEFT",8,y)
  panel:SetPoint("TOPRIGHT",-8,y); panel:SetHeight(118); Solid(panel,0.10,0.10,0.12,1)
  Place(MakeLabel(panel,"CURRENT LOOT",11,1,0.45,0.45),panel,10,-8,300)
  if activeLoot then
    MakeItemLink(panel,activeLoot.item,10,-28,620,16)
  else
    Place(MakeLabel(panel,"No loot up for bid.",14,0.75,0.75,0.75),panel,10,-28,620) end
  -- bid controls
  Place(MakeLabel(panel,"Your bid (points):",12),panel,10,-58,130)
  local bidBox=MakeEdit(panel,70,tostring(db.config.minbid)); bidBox:SetPoint("TOPLEFT",panel,"TOPLEFT",140,-54)
  local kindBtns={}
  for i,k in ipairs({"ms","os","special"}) do
    local b=MakeButton(panel,k:upper(),64,24,k==bidKind)
    b:SetPoint("TOPLEFT",panel,"TOPLEFT",222+(i-1)*70,-54); kindBtns[k]=b
    b:SetScript("OnClick",function() bidKind=k; ClanAODDKP_Refresh() end) end
  local place=MakeButton(panel,"Place Bid",96,24,true); place:SetPoint("TOPLEFT",panel,"TOPLEFT",442,-54)
  place:SetScript("OnClick",function()
    HandleSlash("bid "..(bidBox:GetText() or "").." "..bidKind) end)
  Place(MakeLabel(panel,"Balance: "..(db.points[Me()] or 0).." DKP   Min "..db.config.minbid..
    "   MS > Special > OS   OS pays "..db.config.osCostPct.."%",11,0.75,0.75,0.75),panel,10,-88,620)
  -- officer controls
  local oy=y-128
  Place(MakeLabel(content,"Officer:",12,1,0.45,0.45),content,10,oy-4,70)
  local lootBox=MakeEdit(content,300,"",true); lootBox:SetPoint("TOPLEFT",content,"TOPLEFT",80,oy)
  local open=MakeButton(content,"Open Bidding",110,24,true); open:SetPoint("TOPLEFT",content,"TOPLEFT",388,oy)
  open:SetScript("OnClick",function() HandleSlash("loot "..(lootBox:GetText() or "")) end)
  local award=MakeButton(content,"Award Winner",116,24); award:SetPoint("TOPLEFT",content,"TOPLEFT",506,oy)
  award:SetScript("OnClick",function() HandleSlash("awardloot") end)
  -- interest row: shift-click an item into the box, pick MS/OS/Special above
  local iy=oy-30
  Place(MakeLabel(content,"Interest:",12,1,0.45,0.45),content,10,iy-4,70)
  local intBox=MakeEdit(content,300,"",true); intBox:SetPoint("TOPLEFT",content,"TOPLEFT",80,iy)
  local postInt=MakeButton(content,"Post Interest",110,24,true)
  postInt:SetPoint("TOPLEFT",content,"TOPLEFT",388,iy)
  postInt:SetScript("OnClick",function()
    HandleSlash("interest "..(intBox:GetText() or "").." "..bidKind) end)
  Place(MakeLabel(content,"Shift-click an item to link it into a box.",
    11,0.65,0.65,0.65),content,506,iy-5,180)
  -- bids + interest list
  local child=ScrollArea(226); local cy=0
  cy=SectionTitle(child,cy,"BIDS")
  if activeLoot then
    local bids={} for n,b in pairs(activeLoot.bids) do bids[#bids+1]={name=n,amount=b.amount,kind=b.kind} end
    table.sort(bids,function(a,b) return a.amount>b.amount end)
    if #bids==0 then Place(MakeLabel(child,"No bids yet.",12,0.75,0.75,0.75),child,8,cy-4,620); cy=cy-24 end
    for i,b in ipairs(bids) do local row=Row(child,cy,24,i%2==0)
      Place(MakeLabel(row,b.name,13),row,8,-5,200)
      Place(MakeLabel(row,tostring(b.amount).." DKP",13,1,0.85,0.40),row,220,-5,110)
      Place(MakeLabel(row,b.kind:upper(),12,1,0.45,0.45),row,340,-5,90)
      Place(MakeLabel(row,"balance "..(db.points[b.name] or 0),12,0.75,0.75,0.75),row,440,-5,160)
      cy=cy-26 end
  else Place(MakeLabel(child,"Open bidding above (officer) or /aoddkp loot [Item].",12,0.75,0.75,0.75),child,8,cy-4,620); cy=cy-24 end
  cy=SectionTitle(child,cy-8,"LOOT INTEREST")
  local shown=0
  for _,it in ipairs(db.interest) do shown=shown+1; local row=Row(child,cy,30,shown%2==0)
    Place(MakeLabel(row,it.name,12),row,8,-8,110)
    MakeItemLink(row,it.item,118,-6,230,12)
    Place(MakeLabel(row,"("..it.kind:upper()..")  "..it.status..
      ((it.note and it.note~="") and "  - "..it.note or ""),12),row,352,-8,150)
    if IsOfficer() and it.status=="pending" then
      local acc=MakeButton(row,"Accept",70,22,true); acc:SetPoint("TOPRIGHT",row,"TOPRIGHT",-82,-4)
      acc:SetScript("OnClick",function() Mutate("interestResp",{interestId=it.id,status="accepted"}) end)
      local dec=MakeButton(row,"Decline",70,22); dec:SetPoint("TOPRIGHT",row,"TOPRIGHT",-6,-4)
      dec:SetScript("OnClick",function() Mutate("interestResp",{interestId=it.id,status="declined"}) end) end
    cy=cy-32 end
  if shown==0 then Place(MakeLabel(child,"No interest requests.  /aoddkp interest [Item] ms note",12,0.75,0.75,0.75),child,8,cy-4,620); cy=cy-24 end
  child:SetHeight(math.max(10,-cy)) end

local function ShowPlanner()
  -- create event controls
  Place(MakeLabel(content,"New event (officer):",12,1,0.45,0.45),content,10,-12,150)
  local whenBox=MakeEdit(content,150,"2026-12-20 20:00"); whenBox:SetPoint("TOPLEFT",content,"TOPLEFT",10,-34)
  local titleBox=MakeEdit(content,300,"Molten Core"); titleBox:SetPoint("TOPLEFT",content,"TOPLEFT",168,-34)
  local create=MakeButton(content,"Create Event",110,24,true); create:SetPoint("TOPLEFT",content,"TOPLEFT",476,-34)
  create:SetScript("OnClick",function()
    HandleSlash("event "..(whenBox:GetText() or "").." "..(titleBox:GetText() or "")) end)
  local child=ScrollArea(74); local y=0
  local evs={} for _,e in pairs(db.events) do evs[#evs+1]=e end
  table.sort(evs,function(a,b) return (a.when or "")<(b.when or "") end)
  if #evs==0 then Place(MakeLabel(child,"No events yet. Officers create one above.",12,0.75,0.75,0.75),child,8,-8,620)
    child:SetHeight(40); return end
  for i,e in ipairs(evs) do
    local yes,no,sb=0,0,0; local names={}
    for n,s in pairs(e.signups or {}) do names[#names+1]=n..":"..s
      if s=="yes" then yes=yes+1 elseif s=="standby" then sb=sb+1 else no=no+1 end end
    table.sort(names)
    local row=Row(child,y,58,i%2==0)
    Place(MakeLabel(row,(e.title or "Raid").."   "..(e.when or ""),14,1,0.85,0.40),row,8,-6,390)
    Place(MakeLabel(row,"yes "..yes.."   standby "..sb.."   no "..no,12,0.80,0.80,0.80),row,8,-28,300)
    if #names>0 then Place(MakeLabel(row,table.concat(names,", "),11,0.65,0.65,0.65),row,8,-44,620) end
    for j,st in ipairs({"yes","standby","no"}) do
      local b=MakeButton(row,st:upper(),72,24,st=="yes")
      b:SetPoint("TOPRIGHT",row,"TOPRIGHT",-8-(3-j)*78,-6)
      b:SetScript("OnClick",function() HandleSlash("signup "..e.id.." "..st) end) end
    y=y-62 end
  Place(MakeLabel(child,"Standby = no points, +bench priority. Playing resets bench priority.",11,0.75,0.75,0.75),child,8,y-6,620)
  child:SetHeight(math.max(10,-y+30)) end

local function ShowRoster()
  local top=SearchBar()
  local child=ScrollArea(top+8); local y=0; local names={}
  for n in pairs(db.roster) do if searchText=="" or n:lower():find(searchText:lower(),1,true) then names[#names+1]=n end end
  table.sort(names)
  if #names==0 then Place(MakeLabel(child,"Roster empty. Use Admin > Import Roster.",12,0.75,0.75,0.75),child,8,-8,620)
    child:SetHeight(40); return end
  for i,n in ipairs(names) do local r=db.roster[n]
    local extra={}
    if r.main then extra[#extra+1]="alt of "..r.main end
    if r.prof1 then extra[#extra+1]=r.prof1.." "..(r.prof1Skill or "") end
    if r.prof2 then extra[#extra+1]=r.prof2.." "..(r.prof2Skill or "") end
    if r.keys then extra[#extra+1]="keys: "..r.keys end
    if r.attunements then extra[#extra+1]="attuned: "..r.attunements end
    if r.ready then extra[#extra+1]="ready: "..r.ready end
    local h=#extra>0 and 44 or 26
    local row=Row(child,y,h,i%2==0)
    local cc=CLASS_COLORS[r.class or ""] or {0.93,0.91,0.87}
    Place(MakeLabel(row,n,13,cc[1],cc[2],cc[3]),row,8,-5,180)
    Place(MakeLabel(row,((r.class and r.class~="") and r.class.."  " or "")..(r.rank or ""),12),row,196,-5,200)
    Place(MakeLabel(row,r.core and "CORE" or "",12,1,0.75,0.30),row,404,-5,56)
    Place(MakeLabel(row,"bench "..(r.benchPriority or 0),12),row,464,-5,80)
    Place(MakeLabel(row,(r.available and r.available~="unknown") and ("avail "..r.available) or "",12,0.80,0.80,0.80),row,548,-5,92)
    if #extra>0 then Place(MakeLabel(row,table.concat(extra,"  |  "),11,0.70,0.70,0.70),row,8,-26,620) end
    y=y-h-2 end
  child:SetHeight(math.max(10,-y)) end

local function ShowHistory()
  local top=SearchBar()
  local child=ScrollArea(top+8); local y=0
  y=SectionTitle(child,y,"LOOT HISTORY (permanent)")
  local any=false
  for i,h in ipairs(db.lootHistory) do
    if searchText=="" or (h.item..h.winner):lower():find(searchText:lower(),1,true) then any=true
      local row=Row(child,y,24,i%2==0)
      Place(MakeLabel(row,date("%m/%d %H:%M",h.time),11,0.75,0.75,0.75),row,8,-5,86)
      MakeItemLink(row,h.item,100,-3,250,12)
      Place(MakeLabel(row,"-> "..h.winner,13),row,358,-5,140)
      Place(MakeLabel(row,tostring(h.cost).." DKP ("..(h.kind or ""):upper()..")",12),row,506,-5,130)
      y=y-26 end end
  if not any then Place(MakeLabel(child,"No loot awarded yet.",12,0.75,0.75,0.75),child,8,y-4,620); y=y-24 end
  y=SectionTitle(child,y-8,"POINT HISTORY (full, with reasons)")
  any=false
  for i,h in ipairs(db.history) do
    if searchText=="" or (h.name.." "..(h.reason or "")):lower():find(searchText:lower(),1,true) then any=true
      local row=Row(child,y,24,i%2==0)
      Place(MakeLabel(row,date("%m/%d %H:%M",h.time),11,0.75,0.75,0.75),row,8,-5,86)
      Place(MakeLabel(row,h.name,13),row,100,-5,130)
      local d=h.delta or 0
      Place(MakeLabel(row,string.format("%+d",d),13,d>=0 and 0.45 or 1,d>=0 and 0.95 or 0.45,0.45),row,238,-5,56)
      Place(MakeLabel(row,(h.reason or "").."  (by "..(h.by or "")..")",12,0.85,0.85,0.85),row,300,-5,340)
      y=y-26 end end
  if not any then Place(MakeLabel(child,"No point changes yet.",12,0.75,0.75,0.75),child,8,y-4,620); y=y-24 end
  y=SectionTitle(child,y-8,"ATTENDANCE")
  if #db.attendance==0 then Place(MakeLabel(child,"No attendance posted yet.",12,0.75,0.75,0.75),child,8,y-4,620); y=y-24 end
  for i,a in ipairs(db.attendance) do local row=Row(child,y,36,i%2==0)
    Place(MakeLabel(row,date("%m/%d %H:%M",a.time).."  "..(a.raid or "Raid"),12,1,0.85,0.40),row,8,-4,620)
    Place(MakeLabel(row,"present: "..(a.present or ""),11,0.75,0.75,0.75),row,8,-20,620)
    y=y-38 end
  child:SetHeight(math.max(10,-y)) end

local function Stepper(p,x,y,label,key,step,gmOnly)
  Place(MakeLabel(p,label..(gmOnly and " (GM)" or ""),12),p,x,y-4,170)
  local minus=MakeButton(p,"-",26,22); minus:SetPoint("TOPLEFT",p,"TOPLEFT",x+176,y)
  local val=MakeLabel(p,tostring(db.config[key]),13,1,0.85,0.40); Place(val,p,x+208,y-4,44)
  val:SetJustifyH("CENTER")
  local plus=MakeButton(p,"+",26,22); plus:SetPoint("TOPLEFT",p,"TOPLEFT",x+256,y)
  local function change(d) HandleSlash("set "..key.." "..tostring((db.config[key] or 0)+d)) end
  minus:SetScript("OnClick",function() change(-(step or 1)) end)
  plus:SetScript("OnClick",function() change(step or 1) end) end

local function ShowAdmin()
  local c=db.config
  local status=CreateFrame("Frame",nil,content); status:SetPoint("TOPLEFT",8,-8)
  status:SetPoint("TOPRIGHT",-8,-8); status:SetHeight(30); Solid(status,0.45,0.06,0.08,1)
  Place(MakeLabel(status,"You: "..Me().."    GM: "..(IsGM() and "yes" or "no")..
    "    Officer: "..(IsOfficer() and "yes" or "no").."    Revision: "..(db.revision or 0)..
    "    Sync: "..(c.syncEnabled and "on" or "off"),12,1,1,1),status,10,-8,650)
  -- left column: config steppers
  local left=CreateFrame("Frame",nil,content); left:SetPoint("TOPLEFT",8,-48)
  left:SetSize(330,300); Solid(left,0.09,0.09,0.11,1)
  Place(MakeLabel(left,"POINT RULES",13,1,0.45,0.45),left,10,-8,300)
  local rows={{"Points cap","cap",10,true},{"Min bid","minbid",1,false},
    {"Bid increment","increment",1,false},{"Decay %","decay",1,false},
    {"Raid attendance","raid",1,false},{"On-time bonus","ontime",1,false},
    {"Boss kill","boss",1,false},{"First kill","firstkill",1,false},
    {"Officer rank <=","officerRank",1,true}}
  for i,r in ipairs(rows) do Stepper(left,10,-36-(i-1)*28,r[1],r[2],r[3],r[4]) end
  Place(MakeLabel(left,"OS pays "..c.osCostPct.."% - Special pays "..c.specialCostPct..
    "% - Bench: standby = NO points, +priority",11,0.75,0.75,0.75),left,10,-292,320)
  -- right column: actions
  local right=CreateFrame("Frame",nil,content); right:SetPoint("TOPLEFT",338,-48)
  right:SetPoint("TOPRIGHT",-8,-48); right:SetHeight(300); Solid(right,0.09,0.09,0.11,1)
  Place(MakeLabel(right,"AWARD / DEDUCT (reason required)",13,1,0.45,0.45),right,10,-8,320)
  Place(MakeLabel(right,"Name",11,0.75,0.75,0.75),right,10,-32,120)
  Place(MakeLabel(right,"Amount",11,0.75,0.75,0.75),right,150,-32,70)
  local nameBox=MakeEdit(right,132,""); nameBox:SetPoint("TOPLEFT",right,"TOPLEFT",10,-48)
  local amtBox=MakeEdit(right,64,"10"); amtBox:SetPoint("TOPLEFT",right,"TOPLEFT",150,-48)
  local reasonBox=MakeEdit(right,300,"Raid attendance",true); reasonBox:SetPoint("TOPLEFT",right,"TOPLEFT",10,-78)
  local award=MakeButton(right,"Award",100,26,true); award:SetPoint("TOPLEFT",right,"TOPLEFT",10,-108)
  award:SetScript("OnClick",function() HandleSlash("award "..(nameBox:GetText() or "").." "..
    (amtBox:GetText() or "").." "..(reasonBox:GetText() or "")) end)
  local deduct=MakeButton(right,"Deduct",100,26); deduct:SetPoint("TOPLEFT",right,"TOPLEFT",118,-108)
  deduct:SetScript("OnClick",function() HandleSlash("deduct "..(nameBox:GetText() or "").." "..
    (amtBox:GetText() or "").." "..(reasonBox:GetText() or "")) end)
  Place(MakeLabel(right,"RAID NIGHT",13,1,0.45,0.45),right,10,-148,200)
  local raidBox=MakeEdit(right,180,"Molten Core"); raidBox:SetPoint("TOPLEFT",right,"TOPLEFT",10,-170)
  local post=MakeButton(right,"Post Attendance",130,26,true); post:SetPoint("TOPLEFT",right,"TOPLEFT",198,-170)
  post:SetScript("OnClick",function() HandleSlash("raid "..(raidBox:GetText() or "")) end)
  local sbBox=MakeEdit(right,180,""); sbBox:SetPoint("TOPLEFT",right,"TOPLEFT",10,-204)
  local sb=MakeButton(right,"Confirm Standby",130,26); sb:SetPoint("TOPLEFT",right,"TOPLEFT",198,-204)
  sb:SetScript("OnClick",function() HandleSlash("standby "..(sbBox:GetText() or "")) end)
  Place(MakeLabel(right,"Standby name above - no points, +bench priority",11,0.75,0.75,0.75),right,10,-236,320)
  -- bottom action bar
  local actions={{"Apply Decay","decay",true},{"Export Standings","export",false},
    {"Sync Now","sync",false},{"Import Roster","importroster",false}}
  for i,a in ipairs(actions) do
    local b=MakeButton(content,a[1],150,28,a[3])
    b:SetPoint("TOPLEFT",content,"TOPLEFT",8+(i-1)*162,-360)
    b:SetScript("OnClick",function() HandleSlash(a[2]) end) end
  Place(MakeLabel(content,"All slash commands still work: /aoddkp help lists them in chat.",
    11,0.65,0.65,0.65),content,10,-398,650) end


local function ShowBehaviour()
  local c=db.config
  Place(MakeLabel(content,"Behaviour options",16,GOLD[1],GOLD[2],GOLD[3]),content,10,-10,400)
  SliderControl(content,20,-42,250,"Starting bid (min bid)","minbid",1,100,1)
  SliderControl(content,320,-42,250,"Minimum increment","increment",1,50,1)
  SliderControl(content,20,-112,250,"Points cap (GM)","cap",50,1000,10)
  SliderControl(content,320,-112,250,"Decay %","decay",0,50,1)
  local g=Inset(content,10,-182,610,100,"Points earned")
  SliderControl(g,16,-34,130,"Raid","raid",0,50,1)
  SliderControl(g,166,-34,130,"On-time","ontime",0,20,1)
  SliderControl(g,316,-34,130,"Boss kill","boss",0,20,1)
  SliderControl(g,466,-34,130,"First kill","firstkill",0,50,1)
  SliderControl(content,20,-296,180,"Auction timeout (sec)","auctionTimeout",5,60,1)
  SliderControl(content,230,-296,180,"Countdown announce","countdownAnnounce",1,15,1)
  SliderControl(content,440,-296,160,"Officer rank <=","officerRank",0,9,1)
  local y=-366
  Checkbox(content,16,y,"Announce auction start to raid warning","announceStart"); y=y-28
  Checkbox(content,16,y,"Announce bids to raid warning","announceBids"); y=y-28
  Checkbox(content,16,y,"Auto-award loot to winner when timer ends","autoAward"); y=y-28
  Checkbox(content,16,y,"Allow multiple simultaneous auctions","multipleAuctions"); y=y-28
  Checkbox(content,330,-366,"Allow MS bids","allowMS")
  Checkbox(content,330,-392,"Allow OS bids (pays "..c.osCostPct.."%)","allowOS")
  Checkbox(content,330,-418,"Allow Special bids","allowSpecial")
  Checkbox(content,330,-444,"Allow trial bidding","allowTrialBid")
end
local function ShowAppearance()
  Place(MakeLabel(content,"Appearance options",16,GOLD[1],GOLD[2],GOLD[3]),content,10,-10,400)
  local g=Inset(content,10,-44,610,150,"Window")
  SliderControl(g,20,-40,260,"UI scale %","uiScale",70,130,5)
  Place(MakeLabel(g,"AOD red/black theme. Scale applies on reopen.",12,0.8,0.8,0.8),g,16,-118,560)
  Checkbox(content,16,-214,"Lock window position","lockWindow",function(v)
    if frame then frame:SetMovable(not v) end end)
  Checkbox(content,16,-244,"Show minimap button","showMinimap",function(v)
    if ClanAODDKPMinimap then if v then ClanAODDKPMinimap:Show() else ClanAODDKPMinimap:Hide() end end end)
end
local function ShowNotifications()
  Place(MakeLabel(content,"Notification options",16,GOLD[1],GOLD[2],GOLD[3]),content,10,-10,400)
  Checkbox(content,16,-48,"Announce auction start to raid warning","announceStart")
  Checkbox(content,16,-80,"Announce bids to raid warning","announceBids")
  Checkbox(content,16,-112,"Chat message when I bid","notifyBid")
  Checkbox(content,16,-144,"Chat message when loot is awarded","notifyAward")
  Checkbox(content,16,-176,"Chat message on raid signups","notifySignup")
  SliderControl(content,20,-226,240,"Countdown announce (sec)","countdownAnnounce",1,15,1)
end
local function ShowVisibility()
  Place(MakeLabel(content,"Visibility settings",16,GOLD[1],GOLD[2],GOLD[3]),content,10,-10,400)
  Checkbox(content,16,-48,"Show minimap button","showMinimap",function(v)
    if ClanAODDKPMinimap then if v then ClanAODDKPMinimap:Show() else ClanAODDKPMinimap:Hide() end end end)
  Checkbox(content,16,-80,"Lock window position","lockWindow",function(v)
    if frame then frame:SetMovable(not v) end end)
  Place(MakeLabel(content,"Open anytime with /aoddkp or /aod.",12,0.8,0.8,0.8),content,16,-120,560)
end
local function ShowProfiles()
  Place(MakeLabel(content,"Profiles",16,GOLD[1],GOLD[2],GOLD[3]),content,10,-10,400)
  local g=Inset(content,10,-44,610,170,"Current profile")
  Place(MakeLabel(g,"Profile name:",12),g,16,-40,120)
  local box=MakeEdit(g,220,tostring(db.config.profileName or "Default"))
  box:SetPoint("TOPLEFT",g,"TOPLEFT",140,-36)
  local save=MakeButton(g,"Save Profile Name",150,26,true); save:SetPoint("TOPLEFT",g,"TOPLEFT",16,-76)
  save:SetScript("OnClick",function() db.config.profileName=box:GetText(); Print("Profile: "..box:GetText()) end)
  local exp=MakeButton(g,"Export Standings",150,26); exp:SetPoint("TOPLEFT",g,"TOPLEFT",176,-76)
  exp:SetScript("OnClick",function() HandleSlash("export") end)
  local sync=MakeButton(g,"Sync Now",120,26); sync:SetPoint("TOPLEFT",g,"TOPLEFT",336,-76)
  sync:SetScript("OnClick",function() HandleSlash("sync") end)
  Checkbox(g,16,-118,"Guild sync enabled","syncEnabled")
  Place(MakeLabel(content,"Points/history are permanent and shared guild-wide; profiles only name your settings.",
    12,0.8,0.8,0.8),content,16,-234,600)
end

function ClanAODDKP_Refresh() if not content then return end ClearContent()
  for tab,b in pairs(tabButtons) do b.active=(tab==currentTab)
    if b.hl then if b.active then b.hl:Show() else b.hl:Hide() end end
    if b.acc then if b.active then b.acc:Show() else b.acc:Hide() end end
    if b.label then if b.active then b.label:SetTextColor(1,1,1,1)
      else b.label:SetTextColor(GOLD[1],GOLD[2],GOLD[3],1) end end end
  local fn={Standings=ShowStandings,["Loot/Bid"]=ShowLoot,Planner=ShowPlanner,
    Roster=ShowRoster,History=ShowHistory,Admin=ShowAdmin,
    Behaviour=ShowBehaviour,Appearance=ShowAppearance,Notifications=ShowNotifications,
    Visibility=ShowVisibility,Profiles=ShowProfiles}
  ;(fn[currentTab] or ShowStandings)()
  -- Hide orphan scrollbar buttons when the list fits the panel.
  for _,c in ipairs({content:GetChildren()}) do
    if c.GetScrollChild and c.GetVerticalScrollRange then
      local range=c:GetVerticalScrollRange() or 0
      local bar=c.ScrollBar or _G[(c:GetName() or "").."ScrollBar"]
      if bar then if range<=2 then bar:Hide() else bar:Show() end end end end
  if footerText and db then
    local list=SortedStandings(); local myRank="-"
    for i,r in ipairs(list) do if r.name==Me() then myRank="#"..i break end end
    local guild=(GetGuildInfo and select(1,GetGuildInfo("player"))) or "Angels of Death"
    footerText:SetText(string.format("%s  -  %d DKP  -  Rank %s  -  %s  -  Rev %d  -  Sync %s",
      Me() or "",db.points[Me()] or 0,myRank,guild,db.revision or 0,
      db.config.syncEnabled and "on" or "off")) end
end
local NAV={{"Standings","Standings"},{"Loot/Bid","Loot / Bid"},{"Planner","Planner"},
  {"Roster","Roster"},{"History","History"},{"Admin","Admin / Award"},"-",
  {"Behaviour","Behaviour options"},{"Appearance","Appearance options"},
  {"Notifications","Notification options"},{"Visibility","Visibility settings"},
  {"Profiles","Profiles"}}
local function BuildFrame()
  frame=CreateFrame("Frame","ClanAODDKPFrame",UIParent,"BackdropTemplate")
  frame:SetSize(900,600); frame:SetPoint("CENTER")
  frame:SetMovable(not db.config.lockWindow); frame:EnableMouse(true)
  frame:SetFrameStrata("HIGH"); frame:SetClampedToScreen(true)
  if db.config.uiScale then frame:SetScale((db.config.uiScale or 100)/100) end
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart",function(self) if not db.config.lockWindow then self:StartMoving() end end)
  frame:SetScript("OnDragStop",frame.StopMovingOrSizing)
  -- Ornate WoW dialog border, opaque dark panel (reference look)
  frame:SetBackdrop({bgFile="Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile="Interface\\DialogFrame\\UI-DialogBox-Border",tile=true,tileSize=32,edgeSize=32,
    insets={left=11,right=12,top=12,bottom=11}})
  frame:SetBackdropColor(0.10,0.10,0.11,1)
  frame:Hide()
  -- Integrated header bar (no floating plaque)
  local header=CreateFrame("Frame",nil,frame)
  header:SetPoint("TOPLEFT",frame,"TOPLEFT",14,-12); header:SetPoint("TOPRIGHT",frame,"TOPRIGHT",-14,-12)
  header:SetHeight(38); Solid(header,0.30,0.04,0.06,1)
  local hline=header:CreateTexture(nil,"ARTWORK"); hline:SetTexture(WHITE)
  hline:SetPoint("BOTTOMLEFT",header,"BOTTOMLEFT",0,0); hline:SetPoint("BOTTOMRIGHT",header,"BOTTOMRIGHT",0,0)
  hline:SetHeight(2); hline:SetVertexColor(0.85,0.20,0.22,1)
  local crest=MakeLabel(header,"AOD",13,1,1,1); Place(crest,header,14,-11,42)
  local pt=MakeLabel(header,"ClanAOD DKP",16,GOLD[1],GOLD[2],GOLD[3])
  Place(pt,header,58,-10,220)
  Place(MakeLabel(header,"Angels of Death  -  One Clan, Many Worlds",11,0.85,0.78,0.70),header,196,-13,300)
  -- Lock / Show top-left
  local lockCb=CreateFrame("CheckButton",nil,frame,"UICheckButtonTemplate")
  lockCb:SetSize(24,24); lockCb:SetPoint("TOPLEFT",frame,"TOPLEFT",664,-19)
  lockCb:SetChecked(db.config.lockWindow and true or false)
  Place(MakeLabel(frame,"Lock",12,0.93,0.91,0.87),frame,690,-25,42)
  lockCb:SetScript("OnClick",function(self) db.config.lockWindow=self:GetChecked() and true or false
    frame:SetMovable(not db.config.lockWindow) end)
  local showCb=CreateFrame("CheckButton",nil,frame,"UICheckButtonTemplate")
  showCb:SetSize(24,24); showCb:SetPoint("TOPLEFT",frame,"TOPLEFT",738,-19)
  showCb:SetChecked(db.config.showMinimap~=false)
  Place(MakeLabel(frame,"Show",12,0.93,0.91,0.87),frame,764,-25,42)
  showCb:SetScript("OnClick",function(self) local v=self:GetChecked() and true or false
    db.config.showMinimap=v
    if ClanAODDKPMinimap then if v then ClanAODDKPMinimap:Show() else ClanAODDKPMinimap:Hide() end end end)
  local ver=MakeLabel(frame,"v"..VERSION,11,0.75,0.75,0.75); Place(ver,frame,812,-25,62); ver:SetJustifyH("RIGHT")
  -- Left sidebar inset
  local side=Inset(frame,18,-58,196,482)
  local y=-12
  for _,item in ipairs(NAV) do
    if item=="-" then
      local line=side:CreateTexture(nil,"ARTWORK"); line:SetTexture(WHITE)
      line:SetPoint("TOPLEFT",side,"TOPLEFT",10,y-4); line:SetSize(176,1)
      line:SetVertexColor(0.45,0.10,0.12,1); y=y-16
    else
      local key,label=item[1],item[2]
      local b=CreateFrame("Button",nil,side); b:SetSize(184,26)
      b:SetPoint("TOPLEFT",side,"TOPLEFT",6,y)
      local hl=b:CreateTexture(nil,"BACKGROUND"); hl:SetAllPoints(b); hl:SetTexture(WHITE)
      hl:SetVertexColor(0.12,0.28,0.55,1); hl:Hide(); b.hl=hl
      local acc=b:CreateTexture(nil,"ARTWORK"); acc:SetTexture(WHITE)
      acc:SetPoint("TOPLEFT",b,"TOPLEFT",0,0); acc:SetPoint("BOTTOMLEFT",b,"BOTTOMLEFT",0,0)
      acc:SetWidth(3); acc:SetVertexColor(0.95,0.25,0.28,1); acc:Hide(); b.acc=acc
      local dot=b:CreateTexture(nil,"ARTWORK"); dot:SetTexture(WHITE)
      dot:SetPoint("LEFT",b,"LEFT",10,0); dot:SetSize(5,5); dot:SetVertexColor(0.72,0.08,0.10,1)
      local fs=MakeLabel(b,label,13,GOLD[1],GOLD[2],GOLD[3])
      fs:SetPoint("LEFT",b,"LEFT",22,0); fs:SetSize(158,20); b.label=fs
      b:SetScript("OnClick",function() currentTab=key; page=1; ClanAODDKP_Refresh() end)
      b:SetScript("OnEnter",function(self) if not self.active then self.label:SetTextColor(1,1,0.6,1) end end)
      b:SetScript("OnLeave",function(self) if self.active then self.label:SetTextColor(1,1,1,1) else self.label:SetTextColor(GOLD[1],GOLD[2],GOLD[3],1) end end)
      tabButtons[key]=b; y=y-31
    end end
  -- Main inset panel
  local main=Inset(frame,222,-58,660,482)
  content=CreateFrame("Frame",nil,main); content:SetPoint("TOPLEFT",main,"TOPLEFT",8,-8)
  content:SetPoint("BOTTOMRIGHT",main,"BOTTOMRIGHT",-8,8)
  -- Bottom status bar + red Close, bottom right
  local status=Inset(frame,18,-548,730,36)
  footerText=MakeLabel(status,"Points only, no gold",11,0.85,0.85,0.85)
  Place(footerText,status,12,-12,706)
  local close=MakeButton(frame,"Close",120,30,true)
  close:SetPoint("BOTTOMRIGHT",frame,"BOTTOMRIGHT",-18,16)
  close:SetScript("OnClick",function() frame:Hide() end)
end
local function Toggle() if not frame then BuildFrame() end
  if frame:IsShown() then frame:Hide() else frame:Show(); ClanAODDKP_Refresh() end end
local function BuildMinimap()
  local btn=CreateFrame("Button","ClanAODDKPMinimap",Minimap); btn:SetSize(32,32); btn:SetFrameStrata("MEDIUM")
  local backdrop=btn:CreateTexture(nil,"BACKGROUND",nil,-1); backdrop:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  backdrop:SetSize(24,24); backdrop:SetPoint("CENTER"); backdrop:SetVertexColor(0.04,0.04,0.05,1)
  local icon=btn:CreateTexture(nil,"BACKGROUND"); icon:SetTexture("Interface\\AddOns\\"..ADDON.."\\icon")
  icon:SetSize(18,18); icon:SetPoint("CENTER")
  local border=btn:CreateTexture(nil,"OVERLAY"); border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetSize(54,54); border:SetPoint("TOPLEFT")
  local function Place() local a=math.rad(db.minimap.angle or 220)
    btn:SetPoint("CENTER",Minimap,"CENTER",math.cos(a)*80,math.sin(a)*80) end Place()
  btn:RegisterForDrag("LeftButton")
  btn:SetScript("OnDragStart",function(self) self:SetScript("OnUpdate",function()
    local mx,my=Minimap:GetCenter(); local cx,cy=GetCursorPosition(); local sc=Minimap:GetEffectiveScale()
    db.minimap.angle=math.deg(math.atan2(cy/sc-my,cx/sc-mx)); Place() end) end)
  btn:SetScript("OnDragStop",function(self) self:SetScript("OnUpdate",nil) end)
  btn:SetScript("OnClick",Toggle)
  btn:SetScript("OnEnter",function(self) GameTooltip:SetOwner(self,"ANCHOR_LEFT")
    GameTooltip:SetText("ClanAOD DKP\nClick to open"); GameTooltip:Show() end)
  btn:SetScript("OnLeave",function() GameTooltip:Hide() end)
end
-- ---------- slash ----------
local function NeedOfficer() if not IsOfficer() then Print("Officers only.") return false end return true end
HandleSlash=function(msg)
  local cmd,rest=msg:match("^(%S*)%s*(.-)$"); cmd=(cmd or ""):lower()
  if cmd=="" or cmd=="show" then Toggle()
  elseif cmd=="search" then searchText=(rest=="clear") and "" or rest; page=1; Toggle(); if not frame:IsShown() then Toggle() end
  elseif cmd=="award" or cmd=="deduct" then if not NeedOfficer() then return end
    local name,amt,reason=rest:match("^(%S+)%s+(%d+)%s+(.+)$")
    if not name then Print("Usage: /aoddkp "..cmd.." Name 10 Reason (reason required)") return end
    Adjust(name,(cmd=="deduct" and -1 or 1)*tonumber(amt),reason)
  elseif cmd=="set" then local key,val=rest:match("^(%S+)%s+(%S+)$")
    if not key or db.config[key]==nil then Print("Unknown setting. See Admin tab.") return end
    if key=="cap" or key=="officerRank" then if not IsGM() then Print("GM only for cap/permissions.") return end
    elseif not NeedOfficer() then return end
    local num=tonumber(val); if val=="true" then val=true elseif val=="false" then val=false end
    local value=num~=nil and num or val
    if not ValidConfigValue(key,value) then Print("Invalid value for "..key) return end
    Mutate("config",{key=key,value=value})
    Print("Set "..key.." = "..tostring(db.config[key])); ClanAODDKP_Refresh()
  elseif cmd=="raid" then if not NeedOfficer() then return end
    local n=GetNumGroupMembers(); if n==0 then Print("Not in a group.") return end
    local present={}
    for i=1,n do local unit=IsInRaid() and ("raid"..i) or ("party"..i); local name=UnitName(unit)
      if name then present[#present+1]=name; EnsureRoster(name)
        Mutate("bench",{name=name,action="played"})
        Mutate("adjust",{name=name,delta=db.config.raid,reason="Raid attendance "..rest}) end end
    Mutate("attendance",{raid=rest~="" and rest or "Raid",present=table.concat(present,","),standby=""})
    Print("Attendance posted: "..#present.." raiders +"..db.config.raid.." DKP; bench priority reset for players.")
  elseif cmd=="standby" then if not NeedOfficer() then return end
    local name=CapName(rest); if not name then Print("Usage: /aoddkp standby Name") return end
    EnsureRoster(name); Mutate("bench",{name=name,action="standby"})
    Print(name.." confirmed standby: NO points, bench priority now "..(db.roster[name].benchPriority or 0))
  elseif cmd=="loot" then if not NeedOfficer() then return end
    if rest=="" then Print("Usage: /aoddkp loot [Item Link]") return end
    activeLoot={item=rest,bids={}}; Send("LOOT\t"..esc(rest))
    Print("Bidding open: "..rest.." (/aoddkp bid 25 ms|os|special)")
    if db.config.announceStart and IsInRaid() and SendChatMessage then
      SendChatMessage("DKP bidding open: "..rest.." - min "..db.config.minbid.." points","RAID_WARNING") end
    if C_Timer and C_Timer.After then local item=rest
      local cd=db.config.countdownAnnounce or 5
      if (db.config.auctionTimeout or 20)>cd then C_Timer.After((db.config.auctionTimeout or 20)-cd,function()
        if activeLoot and activeLoot.item==item then Print("Bidding closes in "..cd.."s: "..item) end end) end
      C_Timer.After(db.config.auctionTimeout or 20,function()
        if activeLoot and activeLoot.item==item then
          if db.config.autoAward then HandleSlash("awardloot")
          else Print("Auction timeout: "..item.." (officer: Award Winner)") end end end) end
    currentTab="Loot/Bid"; if not frame then BuildFrame() end frame:Show(); ClanAODDKP_Refresh()
  elseif cmd=="bid" then local amt,kind=rest:match("^(%d+)%s*(%a*)$"); amt=tonumber(amt or "")
    kind=(kind or ""):lower(); if kind~="os" and kind~="special" then kind="ms" end
    if not amt then Print("Usage: /aoddkp bid 25 ms|os|special") return end
    if kind=="ms" and db.config.allowMS==false then Print("MS bids disabled.") return end
    if kind=="os" and db.config.allowOS==false then Print("OS bids disabled.") return end
    if kind=="special" and db.config.allowSpecial==false then Print("Special bids disabled.") return end
    if amt<db.config.minbid then Print("Minimum bid "..db.config.minbid) return end
    if amt>(db.points[Me()] or 0) then Print("You have "..(db.points[Me()] or 0).." DKP.") return end
    Send("BID\t"..Me().."\t"..amt.."\t"..kind)
    if activeLoot then activeLoot.bids[Me()]={amount=amt,kind=kind}; ClanAODDKP_Refresh() end
    if db.config.notifyBid~=false then Print("Bid "..amt.." ("..kind:upper()..")") end
    if db.config.announceBids and IsInRaid() and SendChatMessage then
      SendChatMessage(Me().." bids "..amt.." DKP ("..kind:upper()..")","RAID_WARNING") end
  elseif cmd=="awardloot" then if not NeedOfficer() then return end
    if not activeLoot then Print("No loot up.") return end
    local bids={} for n,b in pairs(activeLoot.bids) do bids[#bids+1]={name=n,amount=b.amount,kind=b.kind} end
    if #bids==0 then Print("No bids.") return end
    local prio={ms=1,special=2,os=3}
    table.sort(bids,function(a,b) if prio[a.kind]~=prio[b.kind] then return prio[a.kind]<prio[b.kind] end return a.amount>b.amount end)
    local w=bids[1]; local pct=w.kind=="os" and db.config.osCostPct or (w.kind=="special" and db.config.specialCostPct or 100)
    local cost=math.floor(w.amount*pct/100)
    Mutate("adjust",{name=w.name,delta=-cost,reason="Won "..activeLoot.item.." ("..w.kind:upper()..")"})
    Mutate("lootAward",{item=activeLoot.item,winner=w.name,cost=cost,lootKind=w.kind,raid=rest})
    Print(w.name.." wins "..activeLoot.item.." for "..cost.." DKP ("..w.kind:upper()..")")
    activeLoot=nil; ClanAODDKP_Refresh()
  elseif cmd=="interest" then
    local item,kind,note=rest:match("^(|c%x+|Hitem:.-|h%[.-%]|h|r)%s*(%a*)%s*(.-)$")
    if not item then item,kind,note=rest:match("^(%b[])%s*(%a*)%s*(.-)$") end
    if not item then item,kind,note=rest:match("^(.-)%s+(ms|os|special)%s*(.-)$") end
    if not item or item=="" then Print("Usage: /aoddkp interest [Item] ms note") return end
    kind=(kind or "ms"):lower(); if kind~="os" and kind~="special" then kind="ms" end
    Mutate("interest",{name=Me(),item=item,lootKind=kind,note=note or ""})
    Print("Loot interest posted ("..kind:upper().."): "..item)
  elseif cmd=="interestresp" then if not NeedOfficer() then return end
    local id,status=rest:match("^(%S+)%s+(%a+)$"); if not id then Print("Usage: /aoddkp interestresp <id> accepted|declined") return end
    Mutate("interestResp",{interestId=id,status=status})
  elseif cmd=="event" then if not NeedOfficer() then return end
    local when,title=rest:match("^(%S+%s+%S+)%s+(.+)$"); if not when then Print("Usage: /aoddkp event 2026-12-20 20:00 Molten Core") return end
    local id="E"..Now(); Mutate("eventCreate",{eventId=id,when=when,title=title,raid=title})
    Print("Event "..id..": "..when.." "..title.."  Signup: /aoddkp signup "..id.." yes")
  elseif cmd=="signup" then local id,status=rest:match("^(%S+)%s+(%a+)$")
    status=(status or ""):lower(); if status~="yes" and status~="standby" then status="no" end
    if not db.events[id] then Print("Unknown event "..tostring(id)) return end
    Mutate("signup",{eventId=id,name=Me(),status=status})
    if status=="standby" then EnsureRoster(Me()); Mutate("bench",{name=Me(),action="standby"})
      Print("Signed standby: no points, bench priority up.") else Print("Signed "..status.." for "..id) end
  elseif cmd=="core" or cmd=="avail" then if cmd=="core" and not NeedOfficer() then return end
    local name,val=rest:match("^(%S+)%s+(%S+)$"); name=CapName(name); if not name then Print("Usage: /aoddkp "..cmd.." Name value") return end
    EnsureRoster(name)
    if cmd=="core" then Mutate("roster",{name=name,core=(val=="on" or val=="yes")})
    else Mutate("roster",{name=name,available=val}) end
    Print(name.." "..cmd.." = "..val)
  elseif cmd=="alt" then local alt,main=rest:match("^(%S+)%s+(%S+)$")
    if not alt then Print("Usage: /aoddkp alt AltName MainName") return end
    EnsureRoster(alt); EnsureRoster(main); Mutate("roster",{name=CapName(alt),main=CapName(main)})
    Print(alt.." is alt of "..main)
  elseif cmd=="prof" or cmd=="keys" or cmd=="attune" or cmd=="ready" then
    EnsureRoster(Me())
    if cmd=="prof" then local p,skill=rest:match("^(%S+)%s*(%d*)$"); local r=db.roster[Me()]
      if not r.prof1 or r.prof1==p then Mutate("roster",{name=Me(),prof1=p,prof1Skill=tonumber(skill) or 0})
      else Mutate("roster",{name=Me(),prof2=p,prof2Skill=tonumber(skill) or 0}) end
    elseif cmd=="keys" then Mutate("roster",{name=Me(),keys=rest})
    elseif cmd=="attune" then Mutate("roster",{name=Me(),attunements=rest})
    else Mutate("roster",{name=Me(),ready=rest}) end
    Print("Updated your "..cmd..".")
  elseif cmd=="importroster" then Print("Imported "..ImportGuildRoster().." guild members into roster directory.")
  elseif cmd=="decay" then if not NeedOfficer() then return end
    Mutate("decay",{pct=db.config.decay}); Print("Applied "..db.config.decay.."% decay.")
  elseif cmd=="sync" then Send("HELLO\t"..VERSION.."\t"..(db.revision or 0))
    Print("Sync request sent to guild (revision "..(db.revision or 0).."). Officers online will reply; ops also broadcast live.")
  elseif cmd=="export" then Print("Standings (Discord):")
    for i,r in ipairs(SortedStandings()) do Print(i..". "..r.name.." - "..r.bal) end
  elseif cmd=="help" then Print("Commands: show search award deduct set raid standby loot bid awardloot interest interestresp event signup core avail alt prof keys attune ready importroster decay sync export")
  elseif cmd=="standings" then currentTab="Standings"; Toggle()
  else Print("Commands: show search award deduct set raid standby loot bid awardloot interest event signup core avail alt prof keys attune ready importroster decay sync export") end
end
-- ---------- events / comms ----------
local lastReply={}
local function Throttled(key,seconds)
  local now=GetTime()
  if lastReply[key] and now-lastReply[key]<seconds then return true end
  lastReply[key]=now
  return false end
local function CountKeys(t) local c=0 for _ in pairs(t) do c=c+1 end return c end
local function PurgeBuffers(buffers)
  local now=GetTime()
  for key,buf in pairs(buffers) do if now-buf.started>120 then buffers[key]=nil end end end
local function StoreChunk(buffers,key,i,n,data,maxChunks)
  if not IsNum(n,1,maxChunks) or not IsNum(i,1,n) or i~=math.floor(i) or n~=math.floor(n) or not IsStr(data,255) then return nil end
  PurgeBuffers(buffers)
  local buf=buffers[key]
  if not buf then
    if CountKeys(buffers)>=16 then return nil end
    buf={started=GetTime(),n=n,parts={},got=0}; buffers[key]=buf end
  if buf.n~=n then buffers[key]=nil return nil end
  if buf.parts[i]==nil then buf.parts[i]=data; buf.got=buf.got+1 end
  if buf.got<n then return nil end
  buffers[key]=nil
  return table.concat(buf.parts,"",1,n) end
local function ApplySnapshotSection(sec,decoded,sender)
  if sec=="points" then
    local points={}
    for name,balance in pairs(decoded) do
      if IsName(name) and CapName(name)==name and IsNum(balance,0,10000) then points[name]=math.floor(balance) end end
    db.points=points
  elseif sec=="config" then
    local senderIsGM=SenderIsGM(sender)
    for key,value in pairs(decoded) do
      if type(key)=="string" and not localConfigKeys[key] and ValidConfigValue(key,value)
         and (not gmConfigKeys[key] or senderIsGM) then db.config[key]=value end end
  end
end
local function ParseVersion(text)
  if not IsStr(text,20) then return nil end
  local major,minor,patch=text:match("^v?(%d+)%.(%d+)%.?(%d*)")
  if not major then return nil end
  return tonumber(major),tonumber(minor),tonumber(patch) or 0 end
local function IsNewerVersion(theirs,mine)
  local a1,a2,a3=ParseVersion(theirs)
  local b1,b2,b3=ParseVersion(mine)
  if not a1 or not b1 then return false end
  if a1~=b1 then return a1>b1 end
  if a2~=b2 then return a2>b2 end
  return a3>b3 end
local updateNoticeShown=false
local function NoticeNewerVersion(theirs)
  if updateNoticeShown or not IsNewerVersion(theirs,VERSION) then return end
  updateNoticeShown=true
  Print("A newer version ("..theirs..") is available. Update with WowUp or download it from https://github.com/ClanAODDev/ClanAODDKP/releases") end
local function HandleAddonMessage(text,channel,sender)
  if type(text)~="string" or type(sender)~="string" then return end
  if channel~="GUILD" and channel~="WHISPER" then return end
  local from=CapName(sender)
  if not from or from==Me() then return end
  local parts={} for p in (text.."\t"):gmatch("(.-)\t") do parts[#parts+1]=p end
  local kind=parts[1]
  if kind=="BID" then
    local amount=tonumber(parts[3])
    local bidKind=lootKinds[parts[4]] and parts[4] or "ms"
    if activeLoot and IsNum(amount,0,10000) and amount<=(db.points[from] or 0) then
      activeLoot.bids[from]={amount=amount,kind=bidKind}; ClanAODDKP_Refresh() end
  elseif kind=="LOOT" then
    local item=unesc(parts[2] or "")
    if SenderIsOfficer(from) and item~="" and IsStr(item,600) then
      activeLoot={item=item,bids={}}; Print("Bidding open: "..item) end
  elseif kind=="OP" then ApplyOp(decode(parts[2]),true,from)
  elseif kind=="OPC" then
    if IsStr(parts[2],96) then
      local payload=StoreChunk(chunks,from.."|"..parts[2],tonumber(parts[3]),tonumber(parts[4]),parts[5],24)
      if payload then ApplyOp(decode(payload),true,from) end end
  elseif kind=="HELLO" then
    NoticeNewerVersion(parts[2])
    local theirRev=tonumber(parts[3]) or 0
    if theirRev<(db.revision or 0) then
      if IsInGuild() and IsOfficer() and not Throttled(from.."|HELLO",30) then
        for _,op in ipairs(db.ops) do if (op.rev or 0)>theirRev then local p=encode(op)
          if #p<=240 then Send("OP\t"..p) end end end
        SendSnapshot() end
    elseif theirRev>(db.revision or 0) and SenderIsOfficer(from) then Send("REQ\t"..(db.revision or 0)) end
  elseif kind=="REQ" then
    if IsInGuild() and IsOfficer() and not Throttled(from.."|REQ",30) then SendSnapshot() end
  elseif kind=="SNAP" then
    local sec,rev=parts[2],tonumber(parts[3])
    if (sec=="points" or sec=="config") and IsNum(rev,0,2147483647) and rev>=(db.revision or 0) and SenderIsOfficer(from) then
      local payload=StoreChunk(snapBuf,from.."|"..sec.."|"..rev,tonumber(parts[4]),tonumber(parts[5]),parts[6],120)
      if payload then
        local decoded=decode(payload)
        if type(decoded)=="table" then ApplySnapshotSection(sec,decoded,from); db.revision=rev end
        ClanAODDKP_Refresh() end end
  end
end
local listener=CreateFrame("Frame")
listener:RegisterEvent("ADDON_LOADED"); listener:RegisterEvent("CHAT_MSG_ADDON")
listener:RegisterEvent("PLAYER_ENTERING_WORLD"); listener:RegisterEvent("GUILD_ROSTER_UPDATE")
listener:SetScript("OnEvent",function(_,event,arg1,arg2,channel,sender)
  if event=="ADDON_LOADED" and arg1==ADDON then
    ClanAODDKPDB=ClanAODDKPDB or {}; db=ClanAODDKPDB
    for k,v in pairs(defaults) do if db[k]==nil then db[k]=v end end
    for k,v in pairs(defaults.config) do if db.config[k]==nil then db.config[k]=v end end
    db.version=4
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then C_ChatInfo.RegisterAddonMessagePrefix(PREFIX) end
    BuildMinimap(); ImportGuildRoster(); EnsureRoster(Me())
    if db.config.showMinimap==false and ClanAODDKPMinimap then ClanAODDKPMinimap:Hide() end
    Print("v"..VERSION.." loaded. /aoddkp to open. Points only - no gold.")
  elseif event=="PLAYER_ENTERING_WORLD" and db then
    if GuildRoster then GuildRoster() end
    Send("HELLO\t"..VERSION.."\t"..(db.revision or 0))
  elseif event=="GUILD_ROSTER_UPDATE" and db then ImportGuildRoster()
  elseif event=="CHAT_MSG_ADDON" and arg1==PREFIX and db then HandleAddonMessage(arg2,channel,sender)
  end
end)
SLASH_CLANAODDKP1="/aoddkp"; SLASH_CLANAODDKP2="/aod"; SlashCmdList["CLANAODDKP"]=HandleSlash
