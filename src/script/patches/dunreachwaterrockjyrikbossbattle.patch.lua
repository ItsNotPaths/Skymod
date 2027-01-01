-- pex: beginjyrikbattle bc804f6b
-- pex: teleport 810d7517
-- BeginJyrikBattle only tail-calls Teleport then two independent effects (SetAV, OnUpdate); it
-- needs no change now that Teleport returns at once. Teleport's banish/move/summon beats become a
-- stage plus one timer, same shape as dunReachwaterRockSigdisBossBattle.Duplicate but one actor
-- and six positions. The class already ticks (EndJyrikBattle's own wait, from the S6 split); this
-- patch's OnTick calls that first.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	local split_tick = C.__fn.ontick

	C.TeleStage = rt.sequence("Idle", "Disable", "Move", "Finish")
	C.__vars.teleStage = C.TeleStage.Idle
	C.__vars.teleT = rt.timer(0.0)
	local S = C.TeleStage

	local function swap(self, a, b, near)
		local x, y = self[a], self[b]
		if near and world.ObjectReference.GetDistance(x, near) < world.ObjectReference.GetDistance(y, near) then self[a], self[b] = y, x end
	end

	local steps = {}
	steps[S.Disable] = function(self)
		self:TryToDisable()
		self.teleT = self.teleT + 2.0
		return S.Move
	end
	steps[S.Move] = function(self)
		local actor = world.ReferenceAlias.GetReference(self)
		local player = world.Game.GetPlayer()
		swap(self, "Position1", "Position6", player)
		swap(self, "Position2", "Position6", player)
		swap(self, "Position3", "Position6", player)
		swap(self, "Position4", "Position6", player)
		swap(self, "Position5", "Position6", player)
		swap(self, "Position1", "Position5", actor)
		swap(self, "Position2", "Position5", actor)
		swap(self, "Position3", "Position5", actor)
		swap(self, "Position4", "Position5", actor)
		local spot = world.Utility.RandomInt(1, 4)
		if actor then
			world.ObjectReference.MoveTo(actor, self["Position" .. spot])
			world.ObjectReference.PlaceAtMe(actor, self.SummonFX)
		end
		self.teleT = self.teleT + 1.0
		return S.Finish
	end
	steps[S.Finish] = function(self)
		local actor = world.ReferenceAlias.GetReference(self)
		if actor then
			world.Actor.SetActorValue(actor, "Variable06", 0.0)
			world.ObjectReference.Enable(actor, true)
			world.Actor.SetGhost(actor, false)
			world.Actor.SetAlpha(actor, 0.5, true)
			world.Actor.EvaluatePackage(actor)
			world.Actor.StartCombat(actor, world.Game.GetPlayer())
		end
		self.teleportongoing = false
		return S.Idle
	end

	function C:Teleport()
		if self.teleportongoing then return end -- lock the function
		if not self.battleactive then return end -- Papyrus locks and unlocks with nothing in between
		self.teleportongoing = true
		local actor = world.ReferenceAlias.GetReference(self)
		if actor then
			world.Actor.SetActorValue(actor, "Variable06", 1.0)
			world.Actor.EvaluatePackage(actor)
			world.Actor.SetGhost(actor, true)
			world.ObjectReference.PlaceAtMe(actor, self.BanishFX)
		end
		self.teleStage = S.Disable
		self.teleT = 0.1
	end

	function C:OnTick()
		split_tick(self)
		while self.teleStage ~= S.Idle and self.teleT <= 0 do
			self.teleStage = steps[self.teleStage](self)
		end
	end
end
