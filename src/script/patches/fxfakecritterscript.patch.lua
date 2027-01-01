-- pex: onhit 2ae9f915
-- Hit by the player, a fake critter placed its container, flora and ingredient, showed them 0.01 s
-- later, disabled itself 0.1 s after that and was ready to reset hoursBeforeReset game hours
-- later. Now `hit` walks those steps; the reset wait is a game timer.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Hit = rt.sequence("Idle", "Placed", "Shown", "Resetting")
	local S = C.Hit
	C.__vars.hit = S.Idle
	C.__vars.hit_t = rt.timer(0.0)
	C.__vars.reset_t = rt.gametimer(0.0)
	C.__vars.TickRate = rt.float(0.1)
	local split_tick = C.__fn.ontick

	local function show(self, r)
		if not r then return end
		world.ObjectReference.Enable(r, false)
		world.ObjectReference.MoveToNode(r, self, self.myLocationOffset)
	end

	function C:OnHit(akAggressor, akSource, akProjectile, abPowerAttack, abSneakAttack, abBashAttack, abHitBlocked)
		if akAggressor ~= world.Game.GetPlayer() or self.doOnce ~= 0 then return end
		self.doOnce = 1
		if self.myContainer then self.myContainerRef = world.ObjectReference.PlaceAtMe(self, self.myContainer, 1, false, true) end
		if self.myFlora then self.myFloraRef = world.ObjectReference.PlaceAtMe(self, self.myFlora, 1, false, true) end
		if self.myIngredient then
			self.myIngredientRef = world.ObjectReference.PlaceAtMe(self, self.myIngredient)
			if self.myIngredientRef then world.ObjectReference.MoveToNode(self.myIngredientRef, self, self.myLocationOffset) end
		end
		self.hit = S.Placed
		self.hit_t = 0.01
	end

	function C:OnTick()
		split_tick(self)
		if self.hit == S.Idle then return end
		if self.hit == S.Resetting then
			if self.reset_t > 0 then return end
			self.hit = S.Idle
			self.readyToReset = true
			return
		end
		if self.hit_t > 0 then return end
		if self.hit == S.Placed then
			show(self, self.myContainerRef)
			show(self, self.myFloraRef)
			self.hit = S.Shown
			self.hit_t = self.hit_t + 0.1
		else
			world.ObjectReference.Disable(self)
			self.hit = S.Resetting
			self.reset_t = self.hoursBeforeReset
		end
	end
end
