-- pex: removereffromcontainer cc72925d
-- removeRefFromContainer waited (1 s polls) while the courier talked to the player, then took the
-- item out of his bag and counted one item fewer. The engine's courier API does that removal:
-- at once, or when the dialogue ends (mydocs/s5/todo.md P13).
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	function C:removeRefFromContainer(objectRefToRemove, GiveToPlayer)
		world.Courier.RemoveRef(self.pCourier, self.pCourierContainer, objectRefToRemove, GiveToPlayer or false, self.pWICourierItemCount)
		world.Actor.EvaluatePackage(rt.cast(self.pCourier, "Actor"))
	end
end
