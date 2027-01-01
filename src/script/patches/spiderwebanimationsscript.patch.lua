-- pex: onupdate 6794a541
-- pex: playwebanimations f1a1b65e
-- OnUpdate polled every 5s while webbed: pick a thrash idle, play it (PlayWebAnimations, its own
-- 5s wait), then wait 5s more and loop. PlayWebAnimations stays callable on its own (a mod may
-- call it): action, then its own 5s wait. OnUpdate now starts one cycle; OnTick continues it,
-- waiting out PlayWebAnimations' 5s, then its own 5s gap, then looping if still webbed.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Loop = rt.sequence("Idle", "PlayWait", "Gap")
	C.__vars.loop = C.Loop.Idle
	C.__vars.webT = rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.5)
	local S = C.Loop

	local function eligible(self) return self.inTrigger and not self.stopCondition end

	local function play(self)
		local rand = world.Utility.RandomInt(1, 2)
		if self.webActor then world.Actor.SetActorValue(self.webActor, "Variable03", rand) end
		self:PlayWebAnimations(rand)
	end

	function C:PlayWebAnimations(iRand)
		if iRand == 1 and not self.stopCondition then
			if self.webActor then world.Actor.PlayIdle(self.webActor, self.idleWebThrashShort) end
		elseif iRand == 2 and not self.stopCondition then
			if self.webActor then world.Actor.PlayIdle(self.webActor, self.idleWebThrashShort2) end
		end
		self.loop = S.PlayWait
		self.webT = 5.0
	end

	function C:OnUpdate()
		if self.loop ~= S.Idle then return end -- already looping
		if not eligible(self) then return end
		play(self)
	end

	function C:OnTick()
		if self.loop == S.Idle or self.webT > 0 then return end
		if self.loop == S.PlayWait then
			self.loop = S.Gap
			self.webT = 5.0
			return
		end
		self.loop = S.Idle
		if eligible(self) then play(self) end
	end
end
