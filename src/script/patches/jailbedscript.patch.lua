-- pex: onactivate 2611b352
-- Sleeping in a jail bed read the pick from Show(jailTime) at once. The event now asks; OnTick
-- reads the answer and serves the time.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.asking = rt.bool(false)

	local function player() return world.Game.GetPlayer() end

	function C:OnActivate(akActivateRef)
		if akActivateRef ~= player() then return end
		self.JailTime = 10
		self.asking = true
		world.Message.Show(self.JailBedMsg, self.JailTime)
	end

	function C:OnTick()
		if not self.asking then return end
		local choice = world.Message.Answer(self.JailBedMsg)
		if choice < 0 then return world.Message.Show(self.JailBedMsg, self.JailTime) end
		self.asking = false
		if choice ~= 0 then return end
		world.Game.ServeTime()
	end
end
