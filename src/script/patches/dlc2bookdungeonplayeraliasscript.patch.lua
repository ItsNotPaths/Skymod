-- pex: onenterbleedout 1c63b945 6368943b
-- The alias guarded PlayerInBleedout with its own bInBleedout flag, set around the blocking call.
-- The controller now publishes bPlayerBleedingOut for the whole run; the guard reads that.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	function C:OnEnterBleedout()
		local controller = rt.cast(world.Alias.GetOwningQuest(self), "DLC2BookDungeonControllerScript")
		if controller.bPlayerBleedingOut then return end
		rt.call(controller, "PlayerInBleedout")
	end
end
