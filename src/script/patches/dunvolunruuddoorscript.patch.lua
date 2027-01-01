-- pex: ready.onactivate 8d097059
-- OnActivate ran a door-open cycle (0.5s open, activate the linked door if the player followed,
-- 1.0s, close) when stage 30 was done, then always checked the relics and, once both were in, a
-- 5s "solved" busy cycle. Both cycles are now one stage field; the relic check runs right after
-- the door cycle settles, as Papyrus reached it only after that cycle's waits returned.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	C.Stage = rt.sequence("Idle", "Opening", "Closing", "Solving")
	C.__vars.stage = C.Stage.Idle
	C.__vars.stageT = rt.timer(0.0)
	C.__vars.pendingActor = rt.form("ObjectReference")
	local Ready = rt.state(C, "ready")

	local function relic_check(self)
		if world.ObjectReference.GetItemCount(self.player, self.relic01base) >= 1 then
			world.ObjectReference.RemoveItem(self.player, self.relic01base, world.ObjectReference.GetItemCount(self.player, self.relic01base))
			world.ObjectReference.Enable(self.relic01static)
			world.ObjectReference.PlayGamebryoAnimation(self.door01, "left")
			self.relic01in = true
		end
		if world.ObjectReference.GetItemCount(self.player, self.relic02base) >= 1 then
			world.ObjectReference.RemoveItem(self.player, self.relic02base, world.ObjectReference.GetItemCount(self.player, self.relic02base))
			world.ObjectReference.PlayGamebryoAnimation(self.door01, "left")
			world.ObjectReference.Enable(self.relic02static)
			self.relic02in = true
		end
		if self.relic01in and self.relic02in then
			world.ObjectReference.PlayGamebryoAnimation(self.door01, "right")
			world.ObjectReference.PlayGamebryoAnimation(self.door02, "right")
			self:GotoState("busy")
			self.stage = C.Stage.Solving
			self.stageT = 5.0
		else
			world.Message.Show(self.defaultlacktheitemmsg)
		end
	end

	function Ready:OnActivate(actronaut)
		if world.Quest.GetCurrentStageID(self.myquest) < 10 then
			world.Quest.SetCurrentStageID(self.myquest, 10)
			world.Message.Show(self.defaultlacktheitemmsg)
		end
		if world.Quest.IsStageDone(self.myquest, 30) then
			world.ObjectReference.PlayGamebryoAnimation(self.door01, "forward")
			world.ObjectReference.PlayGamebryoAnimation(self.door02, "forward")
			self:GotoState("busy")
			self.pendingActor = actronaut
			self.stage = C.Stage.Opening
			self.stageT = 0.5
			return -- relic check runs once this cycle closes, below
		end
		if world.Quest.GetCurrentStageID(self.myquest) >= 10 then relic_check(self) end
	end

	function C:OnTick()
		if self.stage == C.Stage.Idle or self.stageT > 0 then return end
		if self.stage == C.Stage.Opening then
			if world.ObjectReference.GetParentCell(self.player) == world.ObjectReference.GetParentCell(self) then
				local ref = world.ObjectReference.GetLinkedRef(self)
				if ref then world.ObjectReference.Activate(ref, self.pendingActor) end
			end
			self.stage = C.Stage.Closing
			self.stageT = 1.0
			return
		end
		if self.stage == C.Stage.Closing then
			world.ObjectReference.PlayGamebryoAnimation(self.door01, "backward")
			world.ObjectReference.PlayGamebryoAnimation(self.door02, "backward")
			self:GotoState("ready")
			self.stage = C.Stage.Idle
			if world.Quest.GetCurrentStageID(self.myquest) >= 10 then relic_check(self) end
			return
		end
		if self.stage == C.Stage.Solving then
			self:GotoState("ready")
			world.Quest.SetCurrentStageID(self.myquest, 30)
			self.stage = C.Stage.Idle
		end
	end
end
