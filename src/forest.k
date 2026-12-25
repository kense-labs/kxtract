// Compact preorder quantized 8-forest GBDT inference engine (Webxtract v10.4 format).
// Formally verified bounds, quantization decoding, and probability invariants.
namespace kxtract;

import std;
import base64;
import binary;
import math;

const FOREST_COUNT: i64 = 8;
const LEAF_MARKER: u8 = 255;
const LEAF_TAG_MIN: u8 = 160;
const MAX_FEATURE_IDX: i64 = 159;

const MODEL_PAGE: i64 = 0;
const MODEL_TITLE: i64 = 1;
const MODEL_AUTHOR: i64 = 2;
const MODEL_DATE: i64 = 3;
const MODEL_ROOT: i64 = 4;
const MODEL_SEMANTIC: i64 = 5;
const MODEL_STRUCTURE: i64 = 6;
const MODEL_COMPLETE: i64 = 7;

// Formally verified helper: decode a quantized 12-bit signed fixed-point leaf tag.
// Tags in [40960, 65534] map linearly via (code - 53248) / 4096.0 into [-3.0, +2.999755859375].
fn leaf_code_valid(tag_hi: u8, tag_lo: u8) -> bool
    ensures valid_iff: result == (tag_hi >= 160 && !(tag_hi == 255 && tag_lo == 255))
{
    return tag_hi >= LEAF_TAG_MIN && !(tag_hi == 255 && tag_lo == 255);
}

fn leaf_code_u32(tag_hi: u8, tag_lo: u8) -> i64
    requires tag_hi >= 160
    ensures in_range: 40960 <= result && result <= 65535
{
    return (tag_hi as i64) * 256 + tag_lo;
}

// Formally verified helper: check next node transition in a flattened preorder tree.
// Left child is always at `idx + 1`; right child is at `right_jump`. Both strictly advance `idx`.
fn next_tree_node(idx: i64, right_jump: i64, go_left: bool, total_nodes: i64) -> i64
    requires 0 <= idx && idx + 1 < total_nodes && idx < right_jump && right_jump < total_nodes
    ensures strictly_advances: result > idx && result < total_nodes
{
    if go_left { return idx + 1; }
    return right_jump;
}

// Formally verified helper: check safe feature slot access before indexing `x[feat]`.
fn feature_index_safe(feat: u8, x_len: i64) -> bool
    ensures safe_iff: result == (feat < x_len)
{
    return feat < x_len;
}

// Formally verified helper: verify remaining bytes before reading a fixed-width field.
fn cursor_has(offset: i64, need: i64, total: i64) -> bool
    requires 0 <= need && 0 <= total
    ensures ok_iff: result == (0 <= offset && offset <= total && need <= total - offset)
{
    if offset < 0 || offset > total { return false; }
    return need <= total - offset;
}

struct ForestDesc {
    bias:        f64 = 0.0,
    roots_start: i64 = 0,
    tree_count:  i64 = 0,
}

struct TreeNode {
    feature: u8  = 0,
    right:   i64 = 0,
    value:   f64 = 0.0,
}

struct ModelBundle {
    loaded:     bool          = false,
    descs:      ForestDesc[8] = [ForestDesc { .. }; 8],
    roots:      i64[512]      = [0; 512],
    roots_len:  i64           = 0,
    nodes:      TreeNode[>..] = [],
}

recursive fn unpack_node(data: const u8[:], offset: i64&, bundle: ModelBundle&, depth: i64) -> bool {
    if depth > 64 { return false; }
    if !cursor_has(offset, 1, data.len) { return false; }
    let idx = bundle.nodes.len;
    let f = data[offset];
    offset += 1;

    if f >= LEAF_TAG_MIN {
        if !cursor_has(offset, 1, data.len) { return false; }
        let lo = data[offset];
        offset += 1;
        let code = leaf_code_u32(f, lo);
        var leaf_val: f64 = 0.0;
        if code == 65535 {
            if !cursor_has(offset, 4, data.len) { return false; }
            let bits = binary::u32be(data, offset);
            offset += 4;
            leaf_val = binary::f32_of_bits(bits);
        } else {
            leaf_val = (code - 53248) / 4096.0;
        }
        bundle.nodes.push(TreeNode { feature: LEAF_MARKER, right: 0, value: leaf_val });
        return true;
    }

    if !cursor_has(offset, 2, data.len) { return false; }
    let hi16 = binary::u16le(data, offset) as u32;
    offset += 2;
    let thr = binary::f32_of_bits(hi16 << 16);

    bundle.nodes.push(TreeNode { feature: f, right: 0, value: thr });

    if !unpack_node(data, offset, bundle, depth + 1) { return false; }
    let right_idx = bundle.nodes.len;
    bundle.nodes[idx].right = right_idx;
    if !unpack_node(data, offset, bundle, depth + 1) { return false; }
    return true;
}

fn load_models_from_bytes(data: const u8[:], bundle: ModelBundle&) -> bool {
    bundle.loaded = false;
    bundle.roots_len = 0;
    bundle.nodes.clear();

    var offset: i64 = 0;
    for m in 0..FOREST_COUNT {
        if !cursor_has(offset, 5, data.len) { return false; }
        let bias = binary::f32_of_bits(binary::u32le(data, offset));
        offset += 4;
        let count: i64 = data[offset];
        offset += 1;

        let roots_start = bundle.roots_len;
        if roots_start + count > 512 { return false; }
        for _ in 0..count {
            bundle.roots[bundle.roots_len] = bundle.nodes.len;
            bundle.roots_len += 1;
            if !unpack_node(data, offset, bundle, 0) { return false; }
        }
        bundle.descs[m] = ForestDesc {
            bias: bias,
            roots_start: roots_start,
            tree_count: count,
        };
    }
    if offset != data.len { return false; }
    bundle.loaded = true;
    return true;
}

fn load_default_models(bundle: ModelBundle&) -> bool {
    var raw: u8[>..] = [];
    if !base64::decode(raw, WEIGHTS_B64) { return false; }
    if raw.len != WEIGHTS_RAW_LEN { return false; }
    return load_models_from_bytes(raw[..], bundle);
}

fn sigmoid(s: f64) -> f64 {
    if s > 40.0 { return 1.0; }
    if s < -40.0 { return 0.0; }
    return 1.0 / (1.0 + exp(-s));
}

fn eval_forest(bundle: const ModelBundle&, model_id: i64, x: const f64[:]) -> f64 {
    if !bundle.loaded || model_id < 0 || model_id >= FOREST_COUNT { return 0.0; }
    let desc = bundle.descs[model_id];
    let total_nodes = bundle.nodes.len;
    var s = desc.bias;
    for t in 0..desc.tree_count {
        var i = bundle.roots[desc.roots_start + t];
        while i >= 0 && i < total_nodes {
            let nd = bundle.nodes[i];
            if nd.feature == LEAF_MARKER {
                s += nd.value;
                break;
            }
            let xval = if feature_index_safe(nd.feature, x.len) { x[nd.feature] } else { 0.0 };
            let go_left = xval <= nd.value;
            let rj = nd.right;
            if i + 1 < total_nodes && i < rj && rj < total_nodes {
                i = next_tree_node(i, rj, go_left, total_nodes);
            } else {
                break;
            }
        }
    }
    return sigmoid(s);
}

fn eval_body(bundle: const ModelBundle&, x: const f64[:]) -> f64 {
    return (eval_forest(bundle, MODEL_SEMANTIC, x) + eval_forest(bundle, MODEL_STRUCTURE, x)) * 0.5;
}
