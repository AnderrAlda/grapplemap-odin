package core

import "core:mem"
import "core:slice"
import "core:strings"
import "core:unicode"
import "core:unicode/utf8"

// Search by text and tags: the original's web search page (src/search.js:273-350, 495-520, 755-765; docs/original.md
// §8.2). The tags of a node or a transition are only its own `tags:` lines: `tags(graph[n])` and `tags(edge)` are
// `tags_in_desc(description)` (src/metadata.hpp:19-20, src/js_conversions.cpp:113,137); a transition does not
// inherit its ends' tags, `trans_kinda_has_tag` looks at them at query time. `db.tags` is every tag of every node and
// sequence, sorted (`set<string>`, src/metadata.cpp:56-62). Anonymous nodes have no description, hence no tags.
//
// Two divergences, both named in tests:
//  1. empty pieces of the text (leading, trailing or repeated spaces) are ignored. The original keeps them, and
//     `any_has_substr(a, "")` is true for any non-empty `a`: an empty piece only rejects entries with neither
//     description nor tags, i.e. anonymous nodes, already out by divergence 2. No result changes;
//  2. anonymous nodes are never results (the original lists them, with description "?", only until the text box
//     is first edited, src/gm.js:570-594).

Tag_Id :: distinct int

// NO_END: `from`/`to` of `entry_matches`/`edge_kinda_has_tag` for a node (it has no ends).
@(private = "file")
NO_END :: -1

// Search_Entry: a node or the own part of an edge. `lines` = lower-cased description lines; `tags` sorted.
Search_Entry :: struct {
	lines: []string,
	tags:  []Tag_Id,
}

// Search_Edge: an edge's own entry and its end nodes (indices into `Search_Index.nodes`).
Search_Edge :: struct {
	lines:    []string,
	tags:     []Tag_Id,
	from, to: int,
}

// Search_Index: everything `search` needs, independent of the `Graph` once built. Its data lives in three blocks of
// `allocator` (`text`, `strs`, `ids`) plus `nodes` and `edges`; it holds no pointer into itself, so a copy is fine,
// but only one copy may be destroyed.
Search_Index :: struct {
	tags:        []string, // `db.tags`: every tag, sorted bytewise, unique; `Tag_Id` indexes it
	// `tags` lower-cased (`any_has_substr` lowers the tag). Every tag is also in a description line, so for now a
	// piece found in a tag is always found in the lines too; kept for fidelity.
	lower_tags:  []string,
	nodes:       []Search_Entry, // one per graph node; anonymous nodes have empty entries
	edges:       []Search_Edge, // one per graph edge, in file order
	named_count: int,
	// Internal storage (the blocks above point into them); do not use outside `search.odin`.
	text:        []byte,
	strs:        []string,
	ids:         []Tag_Id,
	allocator:   mem.Allocator,
}

// Search_Query: `text` is split on ' ' only (JS `split(' ')`); every piece must be found. `include` tags must all
// be present, `exclude` tags all absent.
Search_Query :: struct {
	text:             string,
	include, exclude: []Tag_Id,
}

// Refinement is `tag_refines` (src/search.js:330-350) for one tag over the current results: how many results have
// it (`keep_*`, the original's `*_in`) and how many do not (`drop_*`, `*_out`).
Refinement :: struct {
	tag:                    Tag_Id,
	keep_nodes, keep_steps: int,
	drop_nodes, drop_steps: int,
}

// search_index_build builds the index of `g` in `allocator` (scratch in `context.temp_allocator`). On error nothing
// is left allocated and a zero index is returned. Free with `search_index_destroy`.
search_index_build :: proc(
	g: ^Graph,
	allocator := context.allocator,
) -> (
	idx: Search_Index,
	err: Error,
) {
	Raw :: struct {
		lines: []string,
		tags:  []string,
	}
	count := len(g.nodes) + len(g.edges)
	raws := make([]Raw, count, context.temp_allocator) or_return
	all_tags := make([dynamic]string, context.temp_allocator) or_return
	n_lines := 0
	for i in 0 ..< count {
		desc :=
			g.nodes[i].description if i < len(g.nodes) else g.edges[i - len(g.nodes)].sequence.description
		raws[i].tags = tags_in_desc(desc, context.temp_allocator) or_return
		raws[i].lines = make([]string, len(desc), context.temp_allocator) or_return
		for line, k in desc {
			raws[i].lines[k] = lower_text(line, context.temp_allocator) or_return
		}
		n_lines += len(desc)
		append(&all_tags, ..raws[i].tags) or_return
	}
	slice.sort(all_tags[:])
	tags := slice.unique(all_tags[:])
	lower_tags := make([]string, len(tags), context.temp_allocator) or_return
	n_text, n_ids := 0, 0
	for t, k in tags {
		lower_tags[k] = lower_text(t, context.temp_allocator) or_return
		n_text += len(t) + len(lower_tags[k])
	}
	for r in raws {
		n_ids += len(r.tags)
		for line in r.lines {
			n_text += len(line)
		}
	}

	idx.allocator = allocator
	defer if err != nil {
		search_index_destroy(&idx)
	}
	idx.text = make([]byte, n_text, allocator) or_return
	idx.strs = make([]string, 2 * len(tags) + n_lines, allocator) or_return
	idx.ids = make([]Tag_Id, n_ids, allocator) or_return
	idx.nodes = make([]Search_Entry, len(g.nodes), allocator) or_return
	idx.edges = make([]Search_Edge, len(g.edges), allocator) or_return
	idx.named_count = g.named_count

	text_at, str_at, id_at := 0, 0, 0
	put :: proc(idx: ^Search_Index, text_at: ^int, s: string) -> string {
		n := copy(idx.text[text_at^:], s)
		out := string(idx.text[text_at^:][:n])
		text_at^ += n
		return out
	}
	idx.tags = idx.strs[:len(tags)]
	idx.lower_tags = idx.strs[len(tags):][:len(tags)]
	str_at = 2 * len(tags)
	for t, k in tags {
		idx.tags[k] = put(&idx, &text_at, t)
		idx.lower_tags[k] = put(&idx, &text_at, lower_tags[k])
	}
	for r, i in raws {
		lines := idx.strs[str_at:][:len(r.lines)]
		str_at += len(r.lines)
		for line, k in r.lines {
			lines[k] = put(&idx, &text_at, line)
		}
		ids := idx.ids[id_at:][:len(r.tags)]
		id_at += len(r.tags)
		for t, k in r.tags {
			id, found := slice.binary_search(tags, t)
			assert(found, "every tag is in the table")
			ids[k] = Tag_Id(id)
		}
		// `r.tags` is sorted and unique, so `ids` is too.
		if i < len(g.nodes) {
			idx.nodes[i] = {lines, ids}
		} else {
			e := i - len(g.nodes)
			idx.edges[e] = {lines, ids, g.edges[e].from.node, g.edges[e].to.node}
		}
	}
	return idx, nil
}

// search_index_destroy frees everything of `idx` and leaves it zero.
search_index_destroy :: proc(idx: ^Search_Index) {
	delete(idx.text, idx.allocator)
	delete(idx.strs, idx.allocator)
	delete(idx.ids, idx.allocator)
	delete(idx.nodes, idx.allocator)
	delete(idx.edges, idx.allocator)
	idx^ = {}
}

// tag_id: the id of the tag `name` (exact, case-sensitive), if any.
tag_id :: proc(idx: ^Search_Index, name: string) -> (Tag_Id, bool) {
	k, found := slice.binary_search(idx.tags, name)
	return Tag_Id(k), found
}

// search is `recompute_results` (src/search.js:368-385) with `node_is_selected`/`trans_is_selected`
// (src/search.js:290-327): named node indices and edge indices matching `q`, in file order. Both slices are in
// `allocator` (the caller frees them; `nil` on error); scratch in `context.temp_allocator`.
search :: proc(
	idx: ^Search_Index,
	q: Search_Query,
	allocator := context.allocator,
) -> (
	nodes: []int,
	steps: []int,
	err: Error,
) {
	pieces := query_pieces(q.text) or_return
	found := make([dynamic]int, context.temp_allocator) or_return
	for i in 0 ..< idx.named_count {
		if entry_matches(idx, idx.nodes[i].lines, idx.nodes[i].tags, NO_END, NO_END, q, pieces) {
			append(&found, i) or_return
		}
	}
	nodes = slice.clone(found[:], allocator) or_return
	clear(&found)
	for e, i in idx.edges {
		if entry_matches(idx, e.lines, e.tags, e.from, e.to, q, pieces) {
			append(&found, i) or_return
		}
	}
	steps_err: mem.Allocator_Error
	steps, steps_err = slice.clone(found[:], allocator)
	if steps_err != .None {
		delete(nodes, allocator)
		return nil, nil, steps_err
	}
	return nodes, steps, nil
}

// refinements is the tag dropdown of the original (`refinements`, src/search.js:495-520, with `tag_refines`): for
// every tag in `tags` order that is neither in `q.include` nor in `q.exclude`, its counts over the results
// `nodes`/`steps` of `q`, kept only when it splits the nodes or the steps. A tag of the query never splits its own
// results (every result has an included tag, none an excluded one), so, as in the original (`sst[b]`), no query tag
// is offered; the filter matters only if `nodes`/`steps` are not the results of `q`. `nodes`/`steps` must be indices
// returned by `search` on this `idx` (out of range: bounds-check panic). Cost O(tags × (nodes + steps)): call it when
// the query changes, not every frame. The slice is in `allocator`; scratch in `context.temp_allocator`.
refinements :: proc(
	idx: ^Search_Index,
	q: Search_Query,
	nodes, steps: []int,
	allocator := context.allocator,
) -> (
	refs: []Refinement,
	err: Error,
) {
	out := make([dynamic]Refinement, context.temp_allocator) or_return
	for _, k in idx.tags {
		t := Tag_Id(k)
		if slice.contains(q.include, t) || slice.contains(q.exclude, t) {
			continue
		}
		r := Refinement {
			tag = t,
		}
		for n in nodes {
			if has_tag(idx.nodes[n].tags, t) {
				r.keep_nodes += 1
			} else {
				r.drop_nodes += 1
			}
		}
		for s in steps {
			e := &idx.edges[s]
			if edge_kinda_has_tag(idx, e.tags, e.from, e.to, t) {
				r.keep_steps += 1
			} else {
				r.drop_steps += 1
			}
		}
		if (r.keep_nodes != 0 && r.drop_nodes != 0) || (r.keep_steps != 0 && r.drop_steps != 0) {
			append(&out, r) or_return
		}
	}
	return slice.clone(out[:], allocator) or_return, nil
}

// query_pieces is `on_substrs` (src/search.js:755-765): `text` split on ' ' and lower-cased, in
// `context.temp_allocator`. Divergence 1: empty pieces are dropped.
@(private = "file")
query_pieces :: proc(text: string) -> (out: []string, err: mem.Allocator_Error) {
	pieces := make([dynamic]string, context.temp_allocator) or_return
	rest := text
	for piece in strings.split_iterator(&rest, " ") {
		if piece == "" {
			continue
		}
		append(&pieces, lower_text(piece, context.temp_allocator) or_return) or_return
	}
	return pieces[:], nil
}

// entry_matches is `node_is_selected` (`from == NO_END`) or `trans_is_selected`: tags first, then every piece in some
// description line or some own tag. Substrings never look at an edge's end nodes.
@(private = "file")
entry_matches :: proc(
	idx: ^Search_Index,
	lines: []string,
	tags: []Tag_Id,
	from, to: int,
	q: Search_Query,
	pieces: []string,
) -> bool {
	for t in q.include {
		if !edge_kinda_has_tag(idx, tags, from, to, t) {
			return false
		}
	}
	for t in q.exclude {
		if edge_kinda_has_tag(idx, tags, from, to, t) {
			return false
		}
	}
	piece_loop: for p in pieces {
		for line in lines {
			if strings.contains(line, p) {
				continue piece_loop
			}
		}
		for t in tags {
			if strings.contains(idx.lower_tags[t], p) {
				continue piece_loop
			}
		}
		return false
	}
	return true
}

// edge_kinda_has_tag is `trans_kinda_has_tag` (src/search.js:284-289): the own tags, or both end nodes' tags. With
// `from == NO_END` (a node) only the own tags count, `node_has_tag`.
@(private = "file")
edge_kinda_has_tag :: proc(idx: ^Search_Index, tags: []Tag_Id, from, to: int, t: Tag_Id) -> bool {
	if has_tag(tags, t) {
		return true
	}
	return from != NO_END && has_tag(idx.nodes[from].tags, t) && has_tag(idx.nodes[to].tags, t)
}

@(private = "file")
has_tag :: proc(tags: []Tag_Id, t: Tag_Id) -> bool {
	_, found := slice.binary_search(tags, t)
	return found
}

// lower_text is JS `toLowerCase` approximated per rune with `unicode.to_lower` (the simple mapping) over UTF-8:
// it differs from JS only in the context-sensitive and multi-rune cases (final Σ → σ, not ς; İ → i, not i̇)
// and wherever the Unicode versions of `core:unicode` and the JS engine differ.
// Invalid UTF-8 bytes are kept as they are. One allocation of exactly the result's size.
@(private)
lower_text :: proc(
	s: string,
	allocator := context.allocator,
) -> (
	lowered: string,
	err: mem.Allocator_Error,
) {
	size := 0
	for i := 0; i < len(s); {
		r, w := utf8.decode_rune_in_string(s[i:])
		size += 1 if r == utf8.RUNE_ERROR && w <= 1 else utf8.rune_size(unicode.to_lower(r))
		i += max(w, 1)
	}
	out := make([]byte, size, allocator) or_return
	n := 0
	for i := 0; i < len(s); {
		r, w := utf8.decode_rune_in_string(s[i:])
		if r == utf8.RUNE_ERROR && w <= 1 {
			out[n] = s[i]
			n += 1
		} else {
			b, bn := utf8.encode_rune(unicode.to_lower(r))
			n += copy(out[n:], b[:bn])
		}
		i += max(w, 1)
	}
	return string(out), nil
}
