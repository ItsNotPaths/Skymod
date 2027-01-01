-- pex: fragment_32 8326aab7 e9dcf20b
-- pex: fragment_50 882acde1
-- pex: fragment_80 30d5ff27
-- Stage fragments that waited on Katria's fades (DLC1LD_GhostScript) or on a 0.5 s pause. Each
-- fragment's rest is now a stage stepped by OnTick next to the split fragment's tick, and waits
-- while Katria's `fade` is not Idle.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.F32 = rt.sequence("Idle", "CatchingUp", "Waiting", "Fading")
	C.F50 = rt.sequence("Idle", "Warping")
	local F32, F50 = C.F32, C.F50
	local v = C.__vars
	v.f32, v.f32_t = F32.Idle, rt.timer(0.0)
	v.f50 = F50.Idle
	v.TickRate = rt.float(0.1)
	local split_tick = C.__fn.ontick

	local function player() return world.Game.GetPlayer() end
	local function katria(self) return rt.cast(world.ReferenceAlias.GetReference(self.Alias_Katria), "DLC1LD_GhostScript") end
	local function katria_settled(self)
		local k = katria(self)
		return not k or k.fade.name == "Idle"
	end

	function C:Fragment_32()
		if self.f32 ~= F32.Idle then return end
		local k, p = katria(self), player()
		if world.Quest.IsStageDone(self, 30) then
			self.f32 = F32.CatchingUp
			if k then rt.call(k, "CatchUp", world.ObjectReference.GetDistance(p, self.KatriaMoveTarget13) > 768 and p or self.KatriaMoveTarget13) end
		elseif world.ObjectReference.GetDistance(p, self.KatriaPuzzleChairMarker) > 768 then
			self.f32 = F32.Waiting
			self.f32_t = 0.5
			if k then
				world.ObjectReference.Disable(k, false)
				world.ObjectReference.MoveTo(k, p)
				rt.call(k, "FadeInNoWait")
			end
		else
			self.f32 = F32.Fading
			world.Quest.SetCurrentStageID(self, 76)
			if k then
				world.ObjectReference.Disable(k)
				world.Actor.EvaluatePackage(k)
				world.Actor.MoveToPackageLocation(k)
				rt.call(k, "FadeIn")
			end
		end
		self:OnTick()
	end

	local function f32_tick(self)
		if self.f32 == F32.CatchingUp and katria_settled(self) then
			self.f32 = F32.Idle
			world.Quest.SetCurrentStageID(self, 80)
		elseif self.f32 == F32.Waiting and self.f32_t <= 0 or self.f32 == F32.Fading and katria_settled(self) then
			self.f32 = F32.Idle
			world.Quest.SetCurrentStageID(self, 77)
			world.Scene.Start(self.DLC1LD_12b_KatriaCommentImpressed)
			world.Quest.SetCurrentStageID(self, 80)
		end
	end

	function C:Fragment_50()
		if self.f50 ~= F50.Idle then return end
		rt.call(rt.cast(self, "DLC1LD_D2QuestScript"), "StopScenes")
		if not world.Quest.IsStageDone(self, 30) then return end
		local k = katria(self)
		if k and world.Actor.IsInCombat(k) then return end -- Papyrus checked again at once, with the same answer
		self.f50 = F50.Warping
		if k then rt.call(k, "Warp", self.KatriaMoveTarget7) end
	end

	local function f50_tick(self)
		if self.f50 ~= F50.Warping or not katria_settled(self) then return end
		self.f50 = F50.Idle
		local k = katria(self)
		if k and world.Actor.IsInCombat(k) then return end
		world.Scene.Start(self.DLC1LD_07_KatriaCommentSealedDoor)
		rt.call(rt.cast(self.DoorSuccessTrigger, "DLC1LD_DoorTriggerToggleScript"), "EnableDoorTrigger")
	end

	-- the fade-out, move and fade-in were its last lines
	function C:Fragment_80()
		local k = katria(self)
		if k and not world.Quest.IsStageDone(self, 22) then rt.call(k, "Warp", self.KatriaMoveTarget3) end
	end

	function C:OnTick()
		split_tick(self)
		f32_tick(self)
		f50_tick(self)
	end
end
