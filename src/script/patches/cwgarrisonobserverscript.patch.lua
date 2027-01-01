-- pex: playerleftlocation ae487093
-- playerLeftLocation gave an emptied garrison to the player's side and stopped the quest once
-- setOwner's resets were done. The stop now waits for CWScript's resettingGarrisons.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.stopOwed = rt.bool(false)
	C.__vars.TickRate = rt.float(0.1)
	local Leaving = rt.state(C, "Leaving")

	local function lost_by_enemy(self, loc)
		local cws = self.CWs
		return self.countSoldiers <= 0
			and world.Location.GetKeywordData(loc, rt.get(cws, "CWOwner")) ~= rt.get(cws, "PlayerAllegiance")
			and not world.Form.HasKeyword(loc, rt.get(cws, "CWCapital"))
			and not world.Form.HasKeyword(loc, rt.get(cws, "CWGarrisonDefenderOnly"))
			and not world.Form.HasKeyword(loc, rt.get(cws, "CWFort"))
	end

	local function stop(self)
		world.Form.UnregisterForUpdate(self)
		world.Quest.Stop(self)
	end

	function C:playerLeftLocation()
		if self.stopOwed or self.maxCountSoldiers == 0 then return end
		local loc = world.LocationAlias.GetLocation(self.Garrison)
		if not loc or rt.call(world.Game.GetPlayer(), "IsInLocation", loc) then return end
		if not lost_by_enemy(self, loc) then return stop(self) end
		local cws = self.CWs
		self.stopOwed = true
		self:GotoState("Leaving")
		rt.call(cws, "SetOwner", loc, rt.get(cws, "PlayerAllegiance"), nil, nil, nil, nil, nil, nil, nil, true)
		self:OnTick()
	end

	function Leaving:OnTick()
		if self.CWs.resettingGarrisons then return end
		self.stopOwed = false
		self:GotoState("")
		stop(self)
	end
end
