-- pex: fragment_4 b138eb44
-- Fragment_4 has no wait of its own; it only calls PlaySong, which now returns at once. Nothing
-- else changes. Bard2PlaySong is outside this batch and still the old, latent version.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
    function C:Fragment_4()
        world.Scene.Start(self.MS05KingOlafsFestival_scene)
        rt.call(rt.cast(self.BardSongs, "bardsongsscript"), "PlaySong", world.ReferenceAlias.GetReference(self.alias_Atafalan), "Flute")
        rt.call(rt.cast(self.BardSongs, "bardsongsscript"), "Bard2PlaySong", world.ReferenceAlias.GetReference(self.alias_Jorn), "Drum", true, 0, true)
    end
end
