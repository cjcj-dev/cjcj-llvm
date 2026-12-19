; REQUIRES: aarch64-registered-target, x86-registered-target
; RUN: llc --cangjie-pipeline -mtriple=arm64-apple-darwin -o - %s | FileCheck %s --check-prefix=MACHO
; RUN: llc --cangjie-pipeline -mtriple=x86_64-apple-darwin -o - %s | FileCheck %s --check-prefix=MACHO
; RUN: llc --cangjie-pipeline -mtriple=arm64-apple-ios15.0 -o - %s | FileCheck %s --check-prefix=MACHO
; RUN: llc --cangjie-pipeline -mtriple=x86_64-apple-ios15.0-simulator -o - %s | FileCheck %s --check-prefix=MACHO
; RUN: llc --cangjie-pipeline -mtriple=x86_64-linux-gnu -o - %s | FileCheck %s --check-prefix=ELF
; RUN: llc --cangjie-pipeline -mtriple=aarch64-linux-gnu -o - %s | FileCheck %s --check-prefix=ELF
; RUN: llc --cangjie-pipeline -mtriple=x86_64-w64-mingw32 -o - %s | FileCheck %s --check-prefix=COFF
;
; Check the real metadata emitter, including the separate cjinit table, on all
; native object formats. The map contains only gc "cangjie" functions.
; MACHO: __cjfuncmap
; MACHO: .quad {{.*}}func_begin0
; MACHO-NEXT: .quad .Lmethod_desc.funcmap._map_first
; MACHO: __cjfuncmap
; MACHO: .quad {{.*}}func_begin2
; MACHO-NEXT: .quad .Lmethod_desc.funcmap._map_leaf
; MACHO: __cjfuncmap
; MACHO: .quad {{.*}}func_begin1
; MACHO-NEXT: .quad .Lmethod_desc.funcmap._map_init
; MACHO-NOT: .quad .Lmethod_desc.funcmap._map_plain
; ELF: .section cjmeta_funcmap
; ELF: .quad {{.*}}func_begin0
; ELF: .quad .Lmethod_desc.map_first
; ELF: .Lmethod_desc.map_first
; COFF: .section .cjfuncmap$m
; COFF: .quad {{.*}}func_begin0
; COFF: .quad .Lmethod_desc.map_first

define void @map_first() gc "cangjie" { ret void }
define void @map_init() #0 gc "cangjie" { ret void }
define void @map_leaf() #1 gc "cangjie" { ret void }
define void @map_plain() { ret void }
attributes #0 = { "cjinit" "leaf-function" "gc-leaf-function" }
attributes #1 = { "leaf-function" }
!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"funcmap"}
