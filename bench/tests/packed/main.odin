// host FOLDER STATE SCRIPT [locked]: packs FOLDER/assets in a zip file, and runs main() of a
// script with the assets from there. For packed.sh.
package main

import "core:archive/zip"
import "core:fmt"
import "core:os"
import loki "../../../loki"
import loki_bastion "../../../loki/bastion"
import loki_modules "../../../loki/modules"

main :: proc() {
	zipped := fmt.tprintf("%s.zip", os.args[2])
	zw: zip.Writer
	check(zip.create(&zw, zipped))
	check(zip.write_entry(&zw, "secret.txt", transmute([]u8)string("not an asset")))
	check(zip.write_directory(&zw, fmt.tprintf("%s/assets", os.args[1]), "assets"))
	check(zip.commit(&zw))
	zip.close(&zw)

	pack, err := loki.pack_open(zipped)
	check(err)
	vm := loki.vm_create()
	loki_modules.register(vm, nil)
	if len(os.args) > 4 do loki_bastion.deny_all(vm)
	loki.vm_set_app_pack(vm, pack, os.args[2])
	loki.pack_close(pack)
	src, _ := os.read_entire_file(os.args[3], context.allocator)
	ok := loki.vm_load(vm, string(src), os.args[3])
	r: loki.Value
	if ok do r, ok = loki.vm_call(vm, "main")
	if !ok || loki.is_error(r) {
		fmt.eprintln(loki.error_story(r) if ok else loki.vm_error(vm))
		os.exit(1)
	}
	loki.vm_release(vm, r)
	loki_modules.shutdown()
	loki.vm_destroy(vm)
}

check :: proc(err: zip.Error) {
	if err == nil do return
	fmt.eprintln("zip:", err)
	os.exit(1)
}
