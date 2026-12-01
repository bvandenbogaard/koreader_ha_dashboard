-- Pictures for the picture cards: where they come from, their size, and
-- downloading them only when new or due.

package.loaded["json"] = package.loaded["json"] or require("dkjson")
package.loaded["logger"] = package.loaded["logger"] or { warn = function() end, dbg = function() end }

local HAImages = require("ha_images")

-- The start of a PNG of 640 × 360, and of a JPEG of 800 × 400 (after an APP0 segment).
local PNG = "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\2\128\0\0\1\104" .. string.rep("\0", 8)
local JPEG = "\255\216\255\224\0\4ab\255\192\0\17\8\1\144\3\32" .. string.rep("\0", 8)

describe("HAImages.imageSize", function()
    it("reads the size of a PNG, JPEG and GIF", function()
        assert.are.same({ 640, 360 }, { HAImages.imageSize(PNG) })
        assert.are.same({ 800, 400 }, { HAImages.imageSize(JPEG) })
        assert.are.same({ 3, 2 }, { HAImages.imageSize("GIF89a\3\0\2\0") })
    end)

    it("has none for something that isn't an image", function()
        assert.is_nil(HAImages.imageSize("<html>404</html>"))
        assert.is_nil(HAImages.imageSize(nil))
    end)
end)

describe("HAImages.source", function()
    local states = {
        ["camera.door"] = { state = "idle", attributes = { entity_picture = "/api/camera_proxy/camera.door?token=a" } },
        ["image.map"] = { state = "2026-12-01T10:00:00", attributes = { entity_picture = "/api/image_proxy/image.map?token=b" } },
        ["input_select.mode"] = { state = "night", attributes = {} },
    }

    it("takes a camera's snapshot again every few minutes", function()
        local now = 1796034000
        local source = HAImages.source({ entity = "camera.door" }, states, now)
        assert.are.equal("camera.door", source.key)
        assert.are.equal("/api/camera_proxy/camera.door?token=a", source.path)
        assert.are.equal(source.version, HAImages.source({ entity = "camera.door" }, states, now + 1).version)
        assert.are_not.equal(source.version,
            HAImages.source({ entity = "camera.door" }, states, now + HAImages.REFRESH_SECONDS).version)
    end)

    it("takes an image entity's picture again when it changes, not when its token does", function()
        local version = HAImages.source({ entity = "image.map" }, states, 0).version
        states["image.map"].attributes.entity_picture = "/api/image_proxy/image.map?token=c"
        assert.are.equal(version, HAImages.source({ entity = "image.map" }, states, 0).version)
        states["image.map"].state = "2026-12-01T11:00:00"
        assert.are_not.equal(version, HAImages.source({ entity = "image.map" }, states, 0).version)
    end)

    it("picks the picture for a state, else the card's image", function()
        local picture = { image = "/local/day.jpg", state_images = { night = "/local/night.jpg" },
            state_entity = "input_select.mode" }
        assert.are.equal("/local/night.jpg", HAImages.source(picture, states, 0).path)
        states["input_select.mode"].state = "day"
        assert.are.same({ key = "/local/day.jpg", path = "/local/day.jpg", version = "" },
            HAImages.source(picture, states, 0))
        assert.is_nil(HAImages.source({ entity = "camera.gone" }, states, 0))
    end)
end)

describe("HAImages:prepare", function()
    local images, client, now, cache_dir

    before_each(function()
        cache_dir = os.tmpname()
        os.remove(cache_dir)
        now = 1796034000
        client = { paths = {}, data = PNG }
        function client:getImage(path)
            table.insert(self.paths, path)
            return self.data, not self.data and "down" or nil
        end
        images = HAImages:new { client = client, cache_dir = cache_dir, clock = function() return now end }
    end)

    after_each(function()
        os.execute("rm -rf '" .. cache_dir .. "'")
    end)

    it("downloads a picture once and keeps it, with its size", function()
        local sources = { { key = "/local/a.png", path = "/local/a.png", version = "" } }
        assert.is_true(images:prepare(sources))
        assert.is_false(images:prepare(sources))
        assert.are.equal(1, #client.paths)
        local image = images:image("/local/a.png")
        assert.are.equal(640, image.w)
        assert.are.equal(360, image.h)
        local file = io.open(image.file, "rb")
        assert.are.equal(PNG, file:read("*a"))
        file:close()
    end)

    it("downloads it again for a new version, and keeps it for another session", function()
        images:prepare({ { key = "camera.door", path = "/api/camera_proxy/camera.door?token=a", version = "1" } })
        images:prepare({ { key = "camera.door", path = "/api/camera_proxy/camera.door?token=a", version = "2" } })
        assert.are.equal(2, #client.paths)
        local later = HAImages:new { client = client, cache_dir = cache_dir }
        assert.is_not_nil(later:image("camera.door"))
        assert.is_nil(later:image("camera.other"))
    end)

    it("leaves out what isn't an image, and tries again after a few minutes", function()
        client.data = "<html>Not found</html>"
        local sources = { { key = "/local/x.jpg", path = "/local/x.jpg", version = "" } }
        assert.is_false(images:prepare(sources))
        assert.is_nil(images:image("/local/x.jpg"))
        images:prepare(sources)
        assert.are.equal(1, #client.paths)
        now = now + HAImages.REFRESH_SECONDS
        client.data = JPEG
        assert.is_true(images:prepare(sources))
        assert.are.equal(800, images:image("/local/x.jpg").w)
    end)
end)
