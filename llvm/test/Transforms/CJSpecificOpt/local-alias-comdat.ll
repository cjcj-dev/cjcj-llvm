; RUN: opt --cangjie-pipeline -passes=cj-specific-opt -S < %s | FileCheck %s --implicit-check-not=@alias_comdat_
; RUN: opt --cangjie-pipeline -passes=cj-specific-opt --cj-local-alias=false -S < %s | FileCheck %s --check-prefix=OFF --implicit-check-not=@alias_comdat_

; References to COMDAT type info must use the original symbol so the linker
; can resolve them to the prevailing definition when it discards a duplicate.
target triple = "x86_64-unknown-linux-gnu"

$comdat_weak.ti = comdat any
$comdat_linkonce.ti = comdat any

@external.ti = global i32 0 #0
@weak.ti = weak_odr global i32 0 #0
@comdat_weak.ti = weak_odr global i32 0, comdat #0
@comdat_linkonce.ti = linkonce_odr global i32 0, comdat #0

@plain.users = global [2 x ptr] [ptr @external.ti, ptr @weak.ti]
@comdat.users = global [2 x ptr] [ptr @comdat_weak.ti, ptr @comdat_linkonce.ti]
@StaticGenericTIs = private global [3 x ptr] [ptr @weak.ti, ptr @comdat_weak.ti, ptr @comdat_linkonce.ti] #1
@llvm.used = appending global [1 x ptr] [ptr @StaticGenericTIs], section "llvm.metadata"

attributes #0 = { "CFileKlass" }
attributes #1 = { "CFileStaticGenericTI" }

; CHECK: @plain.users = global [2 x ptr] [ptr @alias_external.ti, ptr @alias_weak.ti]
; CHECK: @comdat.users = global [2 x ptr] [ptr @comdat_weak.ti, ptr @comdat_linkonce.ti]
; CHECK: @StaticGenericTIs = private global [3 x ptr] [ptr @alias_weak.ti, ptr @comdat_weak.ti, ptr @comdat_linkonce.ti]
; CHECK: @alias_external.ti = internal alias i32, ptr @external.ti
; CHECK: @alias_weak.ti = internal alias i32, ptr @weak.ti

; OFF: @plain.users = global [2 x ptr] [ptr @external.ti, ptr @weak.ti]
; OFF: @comdat.users = global [2 x ptr] [ptr @comdat_weak.ti, ptr @comdat_linkonce.ti]
; OFF: @StaticGenericTIs = private global [3 x ptr] [ptr @alias_weak.ti, ptr @comdat_weak.ti, ptr @comdat_linkonce.ti]
; OFF: @alias_weak.ti = private alias i32, ptr @weak.ti
