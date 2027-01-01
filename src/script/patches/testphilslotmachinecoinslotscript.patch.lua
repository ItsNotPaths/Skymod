-- pex: default.onactivate 591b5537
-- The coin slot asked which coin and stored the pick on the lever's Deposit property. OnTick
-- reads the pick.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.asking = rt.bool(false)

	function C:OnActivate(trigRef)
		if trigRef ~= world.Game.GetPlayer() then return end
		self.asking = true
		world.Message.Show(self.DepositMsg)
	end

	function C:OnTick()
		if not self.asking then return end
		local choice = world.Message.Answer(self.DepositMsg)
		if choice < 0 then return world.Message.Show(self.DepositMsg) end
		self.asking = false
		rt.set(self.MainScript, "Deposit", choice)
	end
end
