-- pex: endwait c61bc026 3a30f4d5
-- pex: restraindragon db5fe90e e0c546c6
-- pex: validateworldspace dc3b9f49 0736b80b
-- RestrainDragon polled GetFlyingState every 1 s before restraining; EndWait waited 2 s before its
-- calm-removal tail; ValidateWorldspace called EndWait and then ReleaseDragon right after, which
-- must now wait for EndWait's tail when EndWait actually started one (its own HasSpell guard
-- already drops a re-entrant call, exactly as Papyrus's guard did).
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	C.__vars.rdDragon = rt.form("Actor")
	C.__vars.rdActive = rt.bool(false)
	C.__vars.rdT = rt.timer(0.0)
	C.__vars.ewDragon = rt.form("Actor")
	C.__vars.ewT = rt.timer(0.0)
	C.__vars.vwReleaseOwed = rt.bool(false)

	function C:RestrainDragon(bRestrain)
		local dragon = world.ReferenceAlias.GetReference(self.dragonAlias)
		if not dragon then return end
		if not (bRestrain and world.Actor.GetActorValue(dragon, "variable01") ~= 99) then
			world.Actor.SetRestrained(dragon, false)
			return
		end
		self.rdDragon = dragon
		self.rdActive = true
		self.rdT = 0.0
	end

	function C:EndWait()
		local dragon = world.ReferenceAlias.GetReference(self.dragonAlias)
		if not (dragon and world.Actor.HasSpell(dragon, self.DLC2TameDragonNoFlyAbility)) then return end -- not waiting: drop
		self.bAllowRestrain = false
		self:RestrainDragon(false)
		world.Actor.SetCrimeFaction(dragon, self.DLC2TameDragonFaction)
		world.Actor.RemoveSpell(dragon, self.DLC2TameDragonNoFlyAbility)
		world.Actor.RemoveSpell(dragon, self.DLC2abCalmDragon)
		if world.ReferenceAlias.GetReference(self.dragonAlias) ~= dragon then return end
		if world.Actor.GetActorValue(dragon, "variable01") == 0 then world.Actor.SetActorValue(dragon, "variable01", 1) end
		world.Actor.EvaluatePackage(dragon)
		if not self.bMQ06DragonTaming then world.Form.RegisterForSingleUpdateGameTime(self, self.fTameHours) end
		world.Actor.AddSpell(dragon, self.DLC2abCalmDragon)
		self.ewDragon = dragon
		self.ewT = 2.0 -- fresh wait: EndWait is an external entry point
	end

	function C:ValidateWorldspace()
		if world.FormList.HasForm(self.DLC2TameDragonAllowedWorldspaces, world.ObjectReference.GetWorldSpace(world.Game.GetPlayer())) then return end
		local was_waiting = self.ewDragon ~= nil
		self:EndWait()
		if not was_waiting and self.ewDragon ~= nil then
			self.vwReleaseOwed = true -- EndWait just started its tail; release once it settles
		else
			self:ReleaseDragon()
		end
	end

	function C:OnTick()
		if self.rdActive then
			if self.rdT > 0 then return end
			local dragon = self.rdDragon
			if world.Actor.GetFlyingState(dragon) > 0 and self.bAllowRestrain then
				self.rdT = self.rdT + 1.0
				return
			end
			self.rdActive = false
			if self.bAllowRestrain then
				world.Actor.SetRestrained(dragon, true)
				world.Actor.StopCombatAlarm(dragon)
				world.Actor.AddSpell(dragon, self.DLC2abCalmDragon)
			end
			world.Actor.SetPlayerTeammate(dragon, true, false)
		end
		if self.ewDragon and self.ewT <= 0 then
			local dragon = self.ewDragon
			self.ewDragon = nil
			world.Actor.RemoveSpell(dragon, self.DLC2abCalmDragon)
			if world.Actor.IsBeingRidden(dragon) then
				if self.iDragonsRiddenCount == 0 then world.Form.RegisterForSingleUpdate(self, 8.0) end
				if not world.Actor.IsInFaction(dragon, self.DLC2TamedDragonTrackingFaction) then
					rt.call(dragon, "AddToFaction", self.DLC2TamedDragonTrackingFaction)
					self.iDragonsRiddenCount = self.iDragonsRiddenCount + 1
					if self.iDragonsRiddenCount >= self.iDragonsRiddenAchievementCount then
						world.Game.AddAchievement(73)
					end
				end
			end
			if self.vwReleaseOwed then
				self.vwReleaseOwed = false
				self:ReleaseDragon()
			end
		end
	end
end
