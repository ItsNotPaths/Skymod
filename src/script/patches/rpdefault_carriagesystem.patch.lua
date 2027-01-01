-- pex: handleplayersat a8c5daaa
-- pex: trytotravel f18623e3
-- HandlePlayerSat still decides accept/reject synchronously (dead driver, combat, encumbered, no
-- destination); once accepted it used to block for the whole ride (chatter, fade, fade, travel).
-- It now returns true as soon as the ride starts, and a stopwatch plus a stage finish it in
-- OnTick. TryToTravel forwards that same true/false and needs no change.
local rt = require('skymod.rt')
local world = require('skymod.world')

local function trace(msg) world.Debug.Trace("CarriageSystem: " .. msg) end

local Ride = rt.sequence("Idle", "Chatter", "FadeOut", "Hold")

return function(C)
	C.__vars.ride = Ride.Idle
	C.__vars.rideWait = rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.1)

	function C:HandlePlayerSat()
		if self.ride ~= Ride.Idle then
			trace("HandlePlayerSat dropped: a ride is under way")
			return false
		end
		local player = world.Game.GetPlayer()
		if world.Actor.IsDead(self.kCurrentDriver) then
			self:ClearWaitingState()
			return false
		end
		if world.Actor.IsInCombat(player) then return false end
		if self.bPreventPlayerTravelingOverencumbered
			and world.Actor.GetActorValue(player, self.sInventoryWeightAV) > world.Actor.GetActorValue(player, self.sCarryWeightAV) then
			return false
		end
		if not self.kTargetDestination then return false end

		world.Game.DisablePlayerControls()
		local driverScript = rt.cast(self.kCurrentDriver, "carriagedriverscript")
		if driverScript and driverScript.bSitting then
			world.Actor.PlayIdle(self.kCurrentDriver, self.IdleCartDriverIdle)
		end
		self:PayForCarriage()
		world.Actor.SetActorValue(self.kCurrentDriver, self.sDriverChatterControlAV, 2)
		world.ObjectReference.Say(self.kCurrentDriver, self.DialogueCarriageChatterTopic)
		self.ride = Ride.Chatter
		self.rideWait = world.GlobalVariable.GetValue(self.gAllowCarriageDriverChatterTime)
		trace("player sat; chatter for " .. self.rideWait .. " s")
		return true
	end

	-- the class already ticks for the mechanical OnUpdate split; keep it running every tick,
	-- and never put this in a state (script-api.md, "A class that already has OnTick")
	local split_tick = C.__fn.ontick
	function C:OnTick()
		split_tick(self)
		if self.ride == Ride.Idle or self.rideWait > 0 then return end
		if self.ride == Ride.Chatter then
			self.ride = Ride.FadeOut
			self.rideWait = self.rideWait + 2.0
			world.ImageSpaceModifier.Apply(self.FadeToBlackImod)
			trace("fade out")
		elseif self.ride == Ride.FadeOut then
			self.ride = Ride.Hold
			self.rideWait = self.rideWait + 2.0
			world.ImageSpaceModifier.PopTo(self.FadeToBlackImod, self.FadeToBlackHoldImod)
			trace("hold black")
		else
			self.ride = Ride.Idle
			world.Actor.SetActorValue(self.kCurrentDriver, self.sDriverChatterControlAV, 0)
			self:SkipToDestinationSimple()
			world.Game.EnablePlayerControls()
			trace("arrived; controls back")
		end
	end
end
