-- pex: workresource a3f25bdc
-- WorkResource played the cut and waited for the reset with nothing after; only the play stays.
local world = require('skymod.world')

return function(C)
	function C:WorkResource() world.ObjectReference.PlayAnimation(self, "MillLogChuteCut") end
end
