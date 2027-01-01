-- pex: fragment_0 fc7aaf31
-- Karliah's arrow waited for the werewolf's and then the Vampire Lord's ShiftBack, knocked the
-- player down, and 7 s later moved them to the down marker. The run is `arrow`, stepped by OnTick.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Arrow = rt.sequence("Idle", "Werewolf", "Vampire", "Down")
	local A = C.Arrow
	C.__vars.arrow, C.__vars.arrow_t = A.Idle, rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.1)
	local Busy = rt.state(C, "Busy")

	local function player() return world.Game.GetPlayer() end
	local function werewolf(self) return rt.cast(self.WerewolfQuest, "PlayerWerewolfChangeScript") end
	local function vampire(self) return rt.cast(self.DLC1PlayerVampireQuest, "DLC1PlayerVampireChangeScript") end

	function C:Fragment_0()
		if self.arrow ~= A.Idle then return end
		self.arrow = A.Werewolf
		self:GotoState("Busy")
		if world.Quest.IsRunning(self.WerewolfQuest) then rt.call(werewolf(self), "ShiftBack") end
		self:OnTick()
	end

	function Busy:OnTick()
		if self.arrow == A.Werewolf then
			if werewolf(self).back.name ~= "Idle" then return end
			self.arrow = A.Vampire
			if world.Quest.IsRunning(self.DLC1PlayerVampireQuest) then rt.call(vampire(self), "ShiftBack") end
		end
		if self.arrow == A.Vampire then
			if vampire(self).back.name ~= "Idle" then return end
			self.arrow = A.Down
			self.arrow_t = 7.0
			rt.call(self.Alias_TG05SPMercerAlias, "TryToStopCombat")
			world.Game.ForceFirstPerson()
			world.ObjectReference.Enable(self.pTG05ArrowHitRef)
			world.ImageSpaceModifier.Apply(self.pStrikeandFall)
			world.Game.DisablePlayerControls(true, true, true, true, true, true)
			world.Actor.PlayIdle(player(), self.pKnockdown)
			world.ObjectReference.Enable(self.TG05UnconsciousAudioRef)
		elseif self.arrow == A.Down and self.arrow_t <= 0 then
			self.arrow = A.Idle
			self:GotoState("")
			world.ObjectReference.MoveTo(player(), rt.cast(self, "TG05SPQuestScript").pTG05PlayerDownMarker)
			local karliah = world.ReferenceAlias.GetReference(self.Alias_TG05SPKarliahAlias)
			if karliah then
				world.ObjectReference.Enable(karliah)
				world.Actor.EvaluatePackage(karliah)
			end
			world.Quest.SetCurrentStageID(self, 20)
		end
	end
end
