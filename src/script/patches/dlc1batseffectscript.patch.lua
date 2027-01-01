-- pex: battyloops f632adce
-- BattyLoops moved the bats toward the caster every 0.2 s while bBatsLoopContinue, then sent them
-- home and deleted them 0.25 s later. Now `bats` is that run and a stopwatch paces it.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Bats = rt.sequence("Idle", "Following", "Returning")
	local B = C.Bats
	C.__vars.bats = B.Idle
	C.__vars.bats_sw = rt.stopwatch(0.0)
	local split_tick = C.__fn.ontick

	local function follow(self)
		local fx, caster = self.MyBatsFXObjectRef, self.CasterActor
		if fx then rt.call(fx, "TranslateToRef", caster, world.ObjectReference.GetDistance(caster, fx) + self.fTranslationSpeed, 1) end
	end

	function C:BattyLoops()
		if self.bats ~= B.Idle then return end
		self.bats = B.Following
		self.bats_sw = 0.0
		if self.bBatsLoopContinue then follow(self) end
		self:OnTick()
	end

	local function bats_tick(self)
		if self.bats == B.Following then
			if self.bBatsLoopContinue then
				if self.bats_sw < 0.2 then return end
				self.bats_sw = self.bats_sw - 0.2
				follow(self)
				return
			end
			if self.MyBatsFXObjectRef then rt.call(self.MyBatsFXObjectRef, "TranslateToRef", self.CasterActor, self.fTranslationSpeed, 1) end
			self.bats = B.Returning
			self.bats_sw = 0.0
		elseif self.bats == B.Returning and self.bats_sw >= 0.25 then
			self.bats = B.Idle
			if self.MyBatsFXObjectRef then
				world.ObjectReference.Disable(self.MyBatsFXObjectRef)
				world.ObjectReference.Delete(self.MyBatsFXObjectRef)
			end
			self.MyBatsFXObjectRef = nil
		end
	end

	function C:OnTick()
		split_tick(self)
		bats_tick(self)
	end
end
