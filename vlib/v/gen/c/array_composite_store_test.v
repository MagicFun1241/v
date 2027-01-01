module main

import os
import time
import v.cmdexec

const composite_array_root = os.join_path(os.vtmp_dir(),
	'composite_array_codegen_${os.getpid()}_${time.now().unix_nano()}')

// One function per element kind, so each generated store can be read on its own.
const composite_array_shapes = "
struct Pt {
	x int
	y int
}

interface Shape {
	area() int
}

struct Rect {
	w int
	h int
}

fn (r Rect) area() int {
	return r.w * r.h
}

type Val = int | string

fn checked_point(mut a []Pt, i int, value Pt) {
	a[i] = value
}

fn checked_literal(mut a []Pt, i int) {
	a[i] = Pt{
		x: i + 1
		y: i * 2
	}
}

fn checked_string(mut a []string, i int, value string) {
	a[i] = value
}

fn checked_array(mut a [][]int, i int, value []int) {
	a[i] = value
}

fn checked_interface(mut a []Shape, i int, value Shape) {
	a[i] = value
}

fn checked_sum(mut a []Val, i int, value Val) {
	a[i] = value
}

fn through_pointer(mut a &[]Pt, i int, value Pt) {
	a[i] = value
}

fn main() {
	mut a := [Pt{1, 2}]
	checked_point(mut a, 0, Pt{3, 4})
	assert a[0] == Pt{3, 4}
	checked_literal(mut a, 0)
	assert a[0] == Pt{1, 0}
	mut strs := ['old']
	checked_string(mut strs, 0, 'a')
	assert strs[0] == 'a'
	mut rows := [[1]]
	checked_array(mut rows, 0, [4, 5])
	assert rows[0] == [4, 5]
	mut shapes := [Shape(Rect{0, 0})]
	checked_interface(mut shapes, 0, Shape(Rect{2, 3}))
	assert shapes[0].area() == 6
	mut vals := [Val(1)]
	checked_sum(mut vals, 0, Val('a'))
	assert match vals[0] {
		string {
			true
		}
		else {
			false
		}
	}
	mut b := [Pt{1, 2}]
	through_pointer(mut &b, 0, Pt{5, 6})
	assert b[0] == Pt{5, 6}
	println('ok')
}
"

// The generated C type of each probed element, by function name.
const composite_array_kinds = [['checked_point', 'main__Pt'], ['checked_string', 'string'],
	['checked_array', 'Array'], ['checked_interface', 'Shape'], ['checked_sum', 'Val']]

const composite_array_unsafe_source = '
struct Pt {
	x int
	y int
}

fn unchecked_point(mut a []Pt, i int, value Pt) {
	unsafe {
		a[i] = value
	}
}

fn main() {
	mut a := [Pt{1, 2}]
	unchecked_point(mut a, 0, Pt{3, 4})
	assert a[0] == Pt{3, 4}
}
'

// The right-hand side of a store may read or grow the array it is stored into.
const composite_array_values_source = "
struct Pt {
	x int
	y int
}

interface Shape {
	area() int
}

struct Rect {
	w int
	h int
}

fn (r Rect) area() int {
	return r.w * r.h
}

type Val = int | string

fn val_text(v Val) string {
	return match v {
		int {
			'int ' + v.str()
		}
		string {
			'str ' + v
		}
	}
}

fn rhs_grows(mut xs []Pt) int {
	xs << Pt{9, 9}
	return 7
}

// The right-hand side grows and reallocates the array being stored into: the
// store must land in the new buffer, after the value is computed.
fn store_growing(mut xs []Pt, i int) {
	xs[i] = Pt{
		x: rhs_grows(mut xs)
		y: 1
	}
}

fn store_and_read(mut pts []Pt, i int) string {
	pts[i] = Pt{
		x: i + 1
		y: i * 2
	}
	return pts[i].x.str() + ',' + pts[i].y.str()
}

fn store_mixed(mut strs []string, mut rows [][]int, mut shapes []Shape,
	mut vals []Val) string {
	strs[1] = 'beta'
	rows[1] = [4, 5]
	shapes[1] = Shape(Rect{2, 3})
	vals[1] = Val('str')
	return strs[0] + '/' + strs[1] + ' ' + rows[0].len.str() + '/' + rows[1].len.str() +
		' ' + shapes[0].area().str() + '/' + shapes[1].area().str() + ' ' +
		val_text(vals[0]) + '/' + val_text(vals[1])
}

fn main() {
	mut pts := [Pt{1, 2}, Pt{3, 4}, Pt{5, 6}]
	println(store_and_read(mut pts, 1))
	mut growing := []Pt{len: 1, cap: 1}
	store_growing(mut growing, 0)
	println(growing.len.str() + ' ' + growing[0].x.str() + ',' + growing[0].y.str() +
		' ' + growing[1].x.str() + ',' + growing[1].y.str())
	mut strs := ['alpha', 'old']
	mut rows := [[1, 2, 3], [0]]
	mut shapes := [Shape(Rect{1, 1}), Shape(Rect{0, 0})]
	mut vals := [Val(1), Val(2)]
	println(store_mixed(mut strs, mut rows, mut shapes, mut vals))
}
"

const composite_array_values_expected = ['2,2', '2 7,1 9,9', 'alpha/beta 3/2 1/6 int 1/str str']

const composite_array_panic_source = "
import os

struct Pt {
	x int
	y int
}

fn rhs() Pt {
	println('rhs')
	return Pt{7, 8}
}

fn main() {
	mut xs := [Pt{1, 2}]
	xs[0] = Pt{3, 4}
	println('before')
	xs[os.args[1].int()] = rhs()
	println('after')
}
"

fn testsuite_end() {
	os.rmdir_all(composite_array_root) or {}
}

// composite_array_compiler is the compiler under test. V1-hosted unit tests get
// a shared V3 compiler from their runner.
fn composite_array_compiler() string {
	shared_v3 := os.getenv('V3_TEST_UNIT_SHARED_V3')
	return if shared_v3 != '' { shared_v3 } else { @VEXE }
}

fn composite_array_exec(output string, args []string, environment map[string]string) {
	compiled := cmdexec.run_in_merged_with_env(composite_array_compiler(), args, '', environment)
	if compiled.exit_code != 0 {
		os.rm(output) or {}
	}
	assert compiled.exit_code == 0, compiled.output
}

// composite_array_generate returns the Linux C generated for the source, so
// that the stores can be read without a target toolchain.
fn composite_array_generate(source string, flags []string, name string) !string {
	output := os.join_path(composite_array_root, '${name}.c')
	if !os.is_file(output) {
		os.mkdir_all(composite_array_root)!
		input := os.join_path(composite_array_root, '${name}.v')
		os.write_file(input, source)!
		// MSVC cannot generate the Linux C requested by these probes.
		environment := if os.getenv('VFLAGS').contains('msvc') {
			{
				'VFLAGS': ''
			}
		} else {
			map[string]string{}
		}
		composite_array_exec(output, ['-gc', 'none', '-os', 'linux', '-arch', 'amd64', ...flags,
			'-o', output, input], environment)
	}
	return os.read_file(output)!
}

// composite_array_run compiles the source for the host and runs it.
fn composite_array_run(source string, flags []string, name string) !os.Result {
	os.mkdir_all(composite_array_root)!
	input := os.join_path(composite_array_root, '${name}.v')
	exe := os.join_path(composite_array_root, '${name}.exe')
	os.write_file(input, source)!
	composite_array_exec(exe, ['-gc', 'none', ...flags, '-o', exe, input], map[string]string{})
	return cmdexec.run(exe, [])
}

fn composite_array_body(generated string, name string) string {
	assert generated.contains('void ${name}('), 'missing generated function ${name}'
	return generated.all_after_last('void ${name}(').all_after('{').all_before('\n}').trim_space()
}

fn test_checked_composite_store_has_a_typed_success_path() {
	generated := composite_array_generate(composite_array_shapes, [], 'shapes')!
	for kind in composite_array_kinds {
		body := composite_array_body(generated, kind[0])
		assert body.contains('{ Array* _a0 = a; i64 _i0 = i; ${kind[1]} _v0 = '), body
		assert body.contains('if (_i0 >= 0 && _i0 < _a0->len) { '), body
		// The in-bounds store goes through the typed data pointer. array__set
		// stays as the out-of-range case, so the panic is unchanged.
		assert body.contains('*((${kind[1]}*)_a0->data + (_i0)) = _v0; }' +
			' else { array__set(_a0, _i0, &_v0); }'), body
		assert body.count('array__set(') == 1, body
		assert !body.contains('[]){'), body
	}
	// A compound value on the right-hand side is computed once, like the helper's
	// argument was.
	assert composite_array_body(generated, 'checked_literal').contains('main__Pt _v0 = (main__Pt){'), generated
	// A pointer to an array is stored into without taking its address again.
	assert composite_array_body(generated, 'through_pointer').contains('{ Array* _a0 = (*a);'), generated
}

// The fast path must not change the values the program computes.
fn test_composite_store_keeps_its_result() {
	shapes := composite_array_run(composite_array_shapes, [], 'shapes_run')!
	assert shapes.exit_code == 0, shapes.output
	assert shapes.output.trim_space() == 'ok', shapes.output
	checked := composite_array_run(composite_array_values_source, [], 'values')!
	forced := composite_array_run(composite_array_values_source, ['-force-bounds-checking'],
		'forced')!
	for run in [checked, forced] {
		assert run.exit_code == 0, run.output
		assert run.output.trim_space() == composite_array_values_expected.join('\n'), run.output
	}
}

fn test_out_of_range_composite_store_evaluates_the_value_once_then_panics() {
	// Build once, run every case in its own process.
	os.mkdir_all(composite_array_root)!
	input := os.join_path(composite_array_root, 'panic.v')
	os.write_file(input, composite_array_panic_source)!
	exe := os.join_path(composite_array_root, 'panic.exe')
	composite_array_exec(exe, ['-gc', 'none', '-o', exe, input], map[string]string{})
	for index in ['5', '-1'] {
		run := cmdexec.run(exe, [index])
		assert run.exit_code != 0, run.output
		assert run.output.contains('array.set: index out of range (i,a.len):'), run.output
		// The right-hand side runs exactly once, before the bounds are resolved.
		assert run.output.count('rhs') == 1, run.output
		assert run.output.contains('before'), run.output
		assert !run.output.contains('after'), run.output
	}
}

fn test_unchecked_composite_store_is_the_typed_store() {
	generated := composite_array_generate(composite_array_shapes, ['-d', 'no_bounds_checking'],
		'unchecked')!
	for kind in composite_array_kinds {
		body := composite_array_body(generated, kind[0])
		assert body.contains('; ${kind[1]} _v0 = '), body
		assert body.contains('*((${kind[1]}*)_a0->data + (_i0)) = _v0; }'), body
		// No length is read and no helper is called, as for the scalar store.
		assert !body.contains('->len'), body
		assert !body.contains('array__set('), body
	}
}

fn test_checked_unsafe_keeps_the_checked_helper() {
	// In checked-unsafe mode array__set checks the destination against its
	// registry, which the typed store would bypass.
	os.mkdir_all(composite_array_root)!
	input := os.join_path(composite_array_root, 'checked_unsafe.v')
	output := os.join_path(composite_array_root, 'checked_unsafe.c')
	os.write_file(input, composite_array_shapes)!
	composite_array_exec(output, ['-o', output, '-checked-unsafe', input], map[string]string{})
	generated := os.read_file(output)!
	for kind in composite_array_kinds {
		body := composite_array_body(generated, kind[0])
		assert body.contains('array__set('), body
		assert !body.contains('->data + (_i0)) = _v0;'), body
	}
}

fn test_unsafe_block_keeps_its_direct_store() {
	// An unsafe block stores through the data pointer without a check, and does
	// not pass through the checked composite store.
	generated := composite_array_generate(composite_array_unsafe_source, [], 'unsafe')!
	body := composite_array_body(generated, 'unchecked_point')
	assert body.contains('->data) + (__internal_symbol_ai_0))) = __internal_symbol_av_0; }'), body
	assert !body.contains('array__set('), body
}
