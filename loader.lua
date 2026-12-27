-- BW v1.6 loader (b64, bypass content block)
local G=game
local function S(n) local ok,s=pcall(function() return G:GetService(n) end) if ok then return s end end
local LP=S("Players") and S("Players").LocalPlayer
local pg=LP and (LP:FindFirstChildOfClass("PlayerGui") or LP:FindFirstChild("PlayerGui"))
local gui=Instance.new("ScreenGui") gui.Name="BWBoot" gui.ResetOnSpawn=false
pcall(function() gui.Parent=pg end)
if not gui.Parent then pcall(function() gui.Parent=(gethui and gethui()) or S("CoreGui") end) end
local f=Instance.new("Frame") f.Size=UDim2.new(0,320,0,90) f.Position=UDim2.new(0.5,-160,0,20) f.BackgroundColor3=Color3.fromRGB(18,21,28) f.BorderSizePixel=0 f.Parent=gui
Instance.new("UICorner",f).CornerRadius=UDim.new(0,12)
local tl=Instance.new("TextLabel") tl.Size=UDim2.new(1,-20,1,-20) tl.Position=UDim2.new(0,10,0,10) tl.BackgroundTransparency=1
tl.TextColor3=Color3.fromRGB(236,240,246) tl.Font=Enum.Font.Gotham tl.TextSize=13 tl.TextWrapped=true tl.TextXAlignment=Enum.TextXAlignment.Left tl.TextYAlignment=Enum.TextYAlignment.Top
tl.Text="[BW] boot..." tl.Parent=f
local function msg(s) pcall(function() tl.Text="[BW] "..tostring(s) end) print("[BW] "..tostring(s)) end
local function bad(s) pcall(function() tl.TextColor3=Color3.fromRGB(255,120,120) tl.Text="[BW] "..tostring(s) end) warn("[BW] "..tostring(s)) end

local b64chars="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local b64map={}
for i=1,#b64chars do b64map[b64chars:sub(i,i)]=i-1 end
local function b64decode(s)
  s=s:gsub("[^A-Za-z0-9%+%/=]","")
  local out={}
  local i=1
  while i<=#s do
    local a=b64map[s:sub(i,i)] or 0
    local b=b64map[s:sub(i+1,i+1)] or 0
    local c=s:sub(i+2,i+2)
    local d=s:sub(i+3,i+3)
    local cv = (c=="=") and 0 or (b64map[c] or 0)
    local dv = (d=="=") and 0 or (b64map[d] or 0)
    local n = a*262144 + b*4096 + cv*64 + dv
    local b1 = math.floor(n/65536)%256
    local b2 = math.floor(n/256)%256
    local b3 = n%256
    table.insert(out, string.char(b1))
    if c~="=" then table.insert(out,string.char(b2)) end
    if d~="=" then table.insert(out,string.char(b3)) end
    i=i+4
  end
  return table.concat(out)
end

local src=nil
-- local file
if type(readfile)=="function" then
  for _,p in ipairs({"BlockWarsHub/block_wars_core.lua","/sdcard/Delta/Workspace/BlockWarsHub/block_wars_core.lua","/sdcard/Download/BLOCK_WARS_v1.6_core.lua"}) do
    local ok,d=pcall(readfile,p)
    if ok and type(d)=="string" and #d>1000 then src=d msg("local: "..p) break end
  end
end

local url="https://gist.githubusercontent.com/Havert157/a72981914edf68db6ee080d0e3a87bf6/raw/BLOCK_WARS_B64.txt"
if not src then
  local b64=nil
  msg("fetch b64...")
  local ok,d=pcall(function() return G:HttpGet(url) end)
  if ok and type(d)=="string" and #d>100 then b64=d end
  if not b64 then
    local req=(syn and syn.request) or (http and http.request) or http_request or request
    if type(req)=="function" then
      local ok2,r=pcall(function() return req({Url=url,Method="GET"}) end)
      local d2=ok2 and r and (r.Body or r.body)
      if type(d2)=="string" and #d2>100 then b64=d2 end
    end
  end
  if not b64 then bad("fetch failed (use local file)") return end
  msg("decoding...")
  local ok3,dec=pcall(b64decode,b64)
  if not ok3 or type(dec)~="string" or #dec<1000 then bad("decode failed") return end
  src=dec
end

msg("compile ("..#src..")...")
local fn,err=(loadstring or load)(src,"BWCore")
if not fn then bad("compile: "..tostring(err)) return end
msg("run...")
local ok,ret=pcall(fn)
if not ok then bad("run: "..tostring(ret)) return end
pcall(function() gui:Destroy() end)
print("[BW] ok")
return ret
