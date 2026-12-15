-- The night namespace has exactly forty possible keys. Exercise the real
-- writer, including a forty-first name and a fresh following window.
local lines,emit={},print
print=function(s)lines[#lines+1]=s end
package.loaded.coop_diag=nil
local D=require("coop_diag")
print=emit
local names=[[
bound claim cut_claim cut_damage cut_focus cut_gap cut_lamp cut_life d_clear
d_end d_far d_first d_late d_no_pair d_overlap d_stale d_unknown d_watch death
deny diag_guard gap_cm hurt lamp lamp_on_peer lost near_cm offer pause refusal
removed resume step_alone step_back step_kept step_other step_repeat step_skip
step_trial suppressed
]]
local keys={}
for k in names:gmatch("%S+")do keys[#keys+1]=k end
assert(#keys==40)
local function run(extra,reverse)
  lines={}
  D.bind("C",string.rep("a",32),1)
  for i=1,44 do D.event("night","life",1,i,1,2,4,0,0)end
  for i=1,250 do
    for j=1,40 do
      local k=keys[reverse and 41-j or j]
      if k:match("^step_") or k=="near_cm" or k=="gap_cm" or k=="lamp_on_peer" then
        D.sample("night",k,i%2)
      else D.add("night",k)end
    end
  end
  if extra then D.add("night","overflow_test") end
  D.finish()
  local report,limits,events="",0,0
  for _,s in ipairs(lines)do
    if s:find(" stats night ",1,true)then report=report..s end
    if s:find(" limit night ",1,true)then
      limits=limits+1
      assert(s:find("skipped=1 metrics=1",1,true))
    end
    if s:find(" event night life ",1,true)then events=events+1 end
    assert(not s:find("overflow_test",1,true))
  end
  assert(events==44 and limits==(extra and 1 or 0))
  for _,k in ipairs(keys)do
    local val=k:match("^step_") or k=="near_cm" or k=="gap_cm" or k=="lamp_on_peer"
    local token=" "..k.."="..(val and "250/125/0/1" or "250")
    local _,n=report:gsub(token.."%s","")
    assert(n==1,k)
  end
end
run(false,false)
run(true,true)
run(false,true)
print("PASS all forty night metrics, explicit overflow and fresh window")
