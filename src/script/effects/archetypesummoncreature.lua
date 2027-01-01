-- The Summon Creature archetype: its actor appears where the effect lands and fights for the
-- caster until the effect ends, then goes.
local rt = require('skymod.rt')
local world = require('skymod.world')
local C = rt.class("ArchetypeSummonCreature", nil)
C.__vars = { Summon = rt.form("ActorBase"), summoned = rt.form("Actor") }
C.__autoprop["summon"] = "Summon"

function C:OnEffectStart(target, caster)
  self.summoned = world.ObjectReference.PlaceActorAtMe(target, self.Summon)
  if self.summoned then world.ActiveMagicEffect.Command(self, self.summoned) end
end

function C:OnEffectFinish(target, caster)
  if not self.summoned then return end
  world.ObjectReference.Disable(self.summoned)
  world.ObjectReference.Delete(self.summoned)
end

return C
