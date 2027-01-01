-- pex: fragment_21 f15ad21a
-- Fragment_21 waited 1s between stopping the ambush scenes and starting Aicantar2. The wait is
-- now a timer; the rest of the fragment runs once it clears.
local rt = require('skymod.rt')

return function(C)
	local split_tick = C.__fn.ontick
	C.__vars.f21T = rt.timer_off() -- nil: fragment not running

	function C:Fragment_21()
		if self.f21T ~= nil then return end -- a run happens once
		self.scene_aicantar1:Stop()
		self.scene_labamb1:Stop()
		self.f21T = 1.0
	end

	function C:OnTick()
		split_tick(self)
		if self.f21T == nil or self.f21T > 0 then return end
		self.f21T = nil
		self.scene_aicantar2:Start()
		rt.cast(self.bolteddoor, "doorbar"):SetBarPosition(true)
		self.quarters02inchaos = true
		self.alias_gallery_guard01:TryToAddToFaction(self.secureareaguardfaction)
		self.alias_gallery_guard02:TryToAddToFaction(self.secureareaguardfaction)
		self.alias_gallery_guard03:TryToAddToFaction(self.secureareaguardfaction)
		self.alias_aicantar:TryToAddToFaction(self.secureareaguardfaction)
	end
end
