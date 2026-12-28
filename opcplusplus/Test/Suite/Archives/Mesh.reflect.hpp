#pragma once
#include "Mesh.hpp"

// Handwritten example of the proposed generator output. The archive's
// detail namespace is an implementation hook, not a stable extension API.
// Include after the generated dialect header, before use of the JSON codec.
namespace opcpp::json::detail {
template<auto Member>
struct mesh_member {
    static void save(write_ctx& ctx, const void* obj) {
        write_value(ctx, static_cast<const engine::Mesh*>(obj)->*Member);
    }
    static bool load(read_ctx& ctx, simdjson::ondemand::value& input, void* obj) {
        return read_value(ctx, input, static_cast<engine::Mesh*>(obj)->*Member);
    }
    static inline constexpr json_codec codec{save, load};
};

template<>
struct json_type_desc_accessor<engine::Mesh> {
    static inline constexpr json_field_desc members[] = {
        {"label", 0, JF_DirectFn, &mesh_member<&engine::Mesh::name>::codec},
        {"indices", 0, JF_DirectFn, &mesh_member<&engine::Mesh::indices>::codec},
        {"cache_slot", 0, JF_DirectFn | JF_Transient, &mesh_member<&engine::Mesh::cache_slot>::codec},
    };
    static inline constexpr json_type_desc schema{
        "engine::Mesh", 3, true, nullptr, members, nullptr, nullptr, nullptr
    };
    static const json_type_desc* get() { return &schema; }
};

template<>
struct json_codec_ops<engine::Mesh, void> {
    static void write(write_ctx& ctx, const engine::Mesh& value) {
        write_object(ctx, &value, json_type_desc_accessor<engine::Mesh>::schema);
    }
    template<class Input>
    static bool read(read_ctx& ctx, Input& input, engine::Mesh& value) {
        simdjson::ondemand::object obj;
        return !input.get_object().get(obj) &&
               read_object(ctx, obj, &value, json_type_desc_accessor<engine::Mesh>::schema);
    }
};
} // namespace opcpp::json::detail
