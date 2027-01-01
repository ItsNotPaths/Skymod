-- The Etherealize archetype: the target is a ghost while the effect runs; no weapon or other
-- actor's spell hits it.
local rt = require('skymod.rt')
local world = require('skymod.world')
local C = rt.class("ArchetypeEtherealize", nil)

function C:OnEffectStart(target, caster) world.Actor.SetGhost(target, true) end
function C:OnEffectFinish(target, caster) world.Actor.SetGhost(target, false) end

return C
