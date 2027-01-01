-- pex: onload 7a098835
-- OnLoad placed the FX, waited 1.5s, then spawned scrap or enabled AI, and (if isMishapDead)
-- waited 1 more second before killing itself. One timer plus a stage covers both waits.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Stage = rt.sequence("Idle", "Placed", "WaitDead", "Done")
	C.__vars.stage = C.Stage.Idle
	C.__vars.t = rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.1)

	local function finish(self)
		self.stage = C.Stage.Done
		world.Actor.RemoveFromFaction(world.Game.GetPlayer(), self.dlc1ld_aetherialstaffbusyfaction)
	end

	function C:OnLoad()
		if self.stage ~= C.Stage.Idle then return end -- a second start is dropped
		world.ObjectReference.PlaceAtMe(self, self.summonvalortargetfxactivator)
		self.stage = C.Stage.Placed
		self.t = 1.5
	end

	function C:OnTick()
		if self.stage == C.Stage.Placed then
			if self.t > 0 then return end
			if self.ismishapscrap then
				local list = self.dlc1ld_aetherialstaffscraplist
				local junk = world.Utility.RandomInt(4, 7)
				while junk > 0 do
					local idx = world.Utility.RandomInt(0, world.FormList.GetSize(list) - 1)
					local scrap = world.ObjectReference.PlaceAtMe(self, world.FormList.GetAt(list, idx))
					if scrap then
						world.ObjectReference.ApplyHavokImpulse(scrap, world.Utility.RandomFloat(-1.0, 1.0),
							world.Utility.RandomFloat(-1.0, 1.0), 1, world.Utility.RandomFloat(5, 25))
					end
					junk = junk - 1
				end
				world.ObjectReference.Disable(self)
				world.ObjectReference.Delete(self)
			else
				world.Actor.EnableAI(self, true)
				world.Actor.SetAlpha(self, 1, true)
			end
			if self.ismishapdead then
				self.stage = C.Stage.WaitDead
				self.t = self.t + 1.0
				return
			end
			return finish(self)
		end
		if self.stage == C.Stage.WaitDead then
			if self.t > 0 then return end
			world.Actor.Kill(self)
			finish(self)
		end
	end
end
