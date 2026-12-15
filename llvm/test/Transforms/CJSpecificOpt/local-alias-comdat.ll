; RUN: opt --cangjie-pipeline -passes=cj-specific-opt --cj-local-alias=true -S < %s | FileCheck %s --check-prefixes=COMMON,ON --implicit-check-not=@alias_comdat_ --implicit-check-not=@alias_extern_weak.ti
; RUN: opt --cangjie-pipeline -passes=cj-specific-opt --cj-local-alias=false -S < %s > %t.once
; RUN: FileCheck %s --check-prefixes=COMMON,OFF --implicit-check-not=@alias_comdat_ --implicit-check-not=@alias_extern_weak.ti --implicit-check-not=@alias_external.ti < %t.once
; RUN: opt --cangjie-pipeline -passes=cj-specific-opt,cj-specific-opt --cj-local-alias=false -S < %s > %t.twice
; RUN: diff %t.once %t.twice

; References to COMDAT type info must use the original symbol so the linker
; can resolve them to the prevailing definition when it discards a duplicate.
; Protected visibility lets StaticGenericTI's relative offsets bind locally
; in shared libraries.
target triple = "x86_64-unknown-linux-gnu"

$comdat_weak.ti = comdat any
$comdat_linkonce.ti = comdat any
$local_ti_group = comdat any

@external.ti = global i32 0 #0
@weak.ti = weak_odr global i32 0 #0
@comdat_weak.ti = weak_odr global i32 0, comdat #0
@comdat_linkonce.ti = linkonce_odr global i32 0, comdat #0
@comdat_internal.ti = internal global i32 0, comdat($local_ti_group) #0
@extern_weak.ti = extern_weak global i32 #0
@ae.ti = available_externally global i32 0 #0

@plain.users = global [2 x ptr] [ptr @external.ti, ptr @weak.ti]
@comdat.users = global [2 x ptr] [ptr @comdat_weak.ti, ptr @comdat_linkonce.ti]
@StaticGenericTIs = private global [7 x ptr] [ptr @external.ti, ptr @weak.ti, ptr @comdat_weak.ti, ptr @comdat_linkonce.ti, ptr @comdat_internal.ti, ptr @extern_weak.ti, ptr @ae.ti] #1
@llvm.used = appending global [1 x ptr] [ptr @StaticGenericTIs], section "llvm.metadata"

attributes #0 = { "CFileKlass" }
attributes #1 = { "CFileStaticGenericTI" }

; COMMON: @comdat_weak.ti = weak_odr protected global i32 0, comdat
; COMMON: @comdat_linkonce.ti = linkonce_odr protected global i32 0, comdat
; COMMON: @comdat_internal.ti = internal global i32 0, comdat($local_ti_group)
; COMMON: @extern_weak.ti = extern_weak global i32
; COMMON: @ae.ti = internal global i32 0
; ON: @plain.users = global [2 x ptr] [ptr @alias_external.ti, ptr @alias_weak.ti]
; OFF: @plain.users = global [2 x ptr] [ptr @external.ti, ptr @weak.ti]
; COMMON: @comdat.users = global [2 x ptr] [ptr @comdat_weak.ti, ptr @comdat_linkonce.ti]
; ON: @StaticGenericTIs = private global [7 x ptr] [ptr @alias_external.ti, ptr @alias_weak.ti, ptr @comdat_weak.ti, ptr @comdat_linkonce.ti, ptr @comdat_internal.ti, ptr @extern_weak.ti, ptr @ae.ti]
; OFF: @StaticGenericTIs = private global [7 x ptr] [ptr @external.ti, ptr @alias_weak.ti, ptr @comdat_weak.ti, ptr @comdat_linkonce.ti, ptr @comdat_internal.ti, ptr @extern_weak.ti, ptr @alias_ae.ti]
; ON: @alias_external.ti = internal alias i32, ptr @external.ti
; ON: @alias_weak.ti = internal alias i32, ptr @weak.ti
; OFF: @alias_weak.ti = private alias i32, ptr @weak.ti
; OFF: @alias_ae.ti = private alias i32, ptr @ae.ti
