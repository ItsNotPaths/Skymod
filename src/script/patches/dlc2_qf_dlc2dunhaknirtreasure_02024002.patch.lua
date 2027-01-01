-- pex: fragment_23 11f5ad3e
-- Fragment_23 closed the exit, shook the camera, waited 1 s, added the dread music, waited 1 s
-- more, then started Haknir's battle. The class already ticks (S6 split, fragment_1's timer); we
-- call that first, then carry our own two waits as a stage field.
local rt = require('skymod.rt')
local world = require('skymod.world')

local Frag23 = rt.sequence("Idle", "Dread", "Battle")

return function(C)
	C.__vars.frag23 = Frag23.Idle
	C.__vars.frag23T = rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.1)

	function C:fragment_23()
		if self.frag23 ~= Frag23.Idle then return end -- a run happens once
		world.Quest.SetObjectiveCompleted(self, 70)
		world.ObjectReference.Enable(self.dlc2dunhaknirrotatingdoorcollision, false)
		world.ObjectReference.Enable(self.dlc2dunhaknirrotatingdoorcollision2, false)
		world.ObjectReference.Activate(self.haknirrotatingdoor, self.haknirrotatingdoor)
		world.Game.ShakeController(0.5, 0.5, 3)
		world.Game.ShakeCamera(nil, 0.5, 3)
		world.Sound.Play(self.ambrumbleshakegreybeards, world.Game.GetPlayer())
		self.frag23, self.frag23T = Frag23.Dread, 1.0
	end

	local split_tick = C.__fn.ontick
	function C:OnTick()
		split_tick(self)
		if self.frag23T > 0 then return end
		if self.frag23 == Frag23.Dread then
			world.MusicType.Add(self.musdread)
			self.frag23, self.frag23T = Frag23.Battle, 1.0
		elseif self.frag23 == Frag23.Battle then
			local haknir = world.ReferenceAlias.GetReference(self.alias_haknir)
			local ref = rt.cast(haknir, "dlc2dunhaknirbossbattlescript")
			if ref then rt.call(ref, "StartBattlePhase", 0) end
			world.Quest.SetObjectiveDisplayed(self, 90)
			self.frag23 = Frag23.Idle
		end
	end
end
