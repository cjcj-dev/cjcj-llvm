; RUN: opt '-passes=cj-devirtual-opt' --cangjie-pipeline -S < %s | FileCheck %s
;
; An interface call on a receiver of known type K0 is devirtualized to the
; function stored in the extension def "<origin K0>_ed_<origin I>". The origin
; names drop the type arguments of generic instances (A<Int64> -> "default:A<T>",
; I<String> -> "default:I<T>"), so the def found by name only describes the
; call if its interface is exactly the called TypeInfo and it has no where
; condition. Otherwise the call must stay virtual.

%TypeTemplate = type { i8*, i8, i8, i16, i16, i8*, i8*, i8*, i8*, %ExtensionDef**, i16 }
%TypeInfo = type { i8*, i8, i8, i16, i32, i8*, i32, i8, i8, i16, i32*, i8*, i8*, i8*, %TypeInfo*, %ExtensionDef**, i8*, i8* }
%ExtensionDef = type { i32, i8, i8, i16, i8*, i8*, i8*, i8* }

@"std.core:Object.ti" = external global %TypeInfo

; class A<T>, instantiated as A<Int64>.
@"default:A.tt" = internal global %TypeTemplate { i8* null, i8 -128, i8 0, i16 0, i16 1, i8* null, i8* null, i8* null, i8* null, %ExtensionDef** null, i16 0 }
@"default:A<Int64>.ti" = internal global %TypeInfo { i8* null, i8 -128, i8 0, i16 0, i32 0, i8* null, i32 0, i8 1, i8 1, i16 0, i32* null, i8* bitcast (%TypeTemplate* @"default:A.tt" to i8*), i8* null, i8* null, %TypeInfo* @"std.core:Object.ti", %ExtensionDef** null, i8* null, i8* null } #0

; interface I<T>, called as I<String>.
@"default:I.tt" = internal global %TypeTemplate { i8* null, i8 -127, i8 0, i16 0, i16 1, i8* null, i8* null, i8* null, i8* null, %ExtensionDef** null, i16 0 }
@"default:I<String>.ti" = internal global %TypeInfo { i8* null, i8 -127, i8 0, i16 0, i32 0, i8* null, i32 0, i8 1, i8 1, i16 0, i32* null, i8* bitcast (%TypeTemplate* @"default:I.tt" to i8*), i8* null, i8* null, %TypeInfo* null, %ExtensionDef** null, i8* null, i8* null } #0

; extend<T> A<T> <: I<T>: the interface is computed by an interface function.
@"default:A<T>_ed_default:I<T>.ft" = internal global [1 x i8*] [i8* bitcast (i64 (i8 addrspace(1)*, %TypeInfo*)* @impl_I to i8*)]
@"default:A<T>_ed_default:I<T>" = internal global %ExtensionDef { i32 1, i8 0, i8 0, i16 1, i8* bitcast (%TypeTemplate* @"default:A.tt" to i8*), i8* bitcast (i8* (i32, %TypeInfo**)* @"default:A<T>_ed_default:I<T>_iFn" to i8*), i8* null, i8* bitcast ([1 x i8*]* @"default:A<T>_ed_default:I<T>.ft" to i8*) }

; interface J<T>; the extension def found by origin name is for J<Int64>, the
; call is on J<String>.
@"default:J.tt" = internal global %TypeTemplate { i8* null, i8 -127, i8 0, i16 0, i16 1, i8* null, i8* null, i8* null, i8* null, %ExtensionDef** null, i16 0 }
@"default:J<Int64>.ti" = internal global %TypeInfo { i8* null, i8 -127, i8 0, i16 0, i32 0, i8* null, i32 0, i8 1, i8 1, i16 0, i32* null, i8* bitcast (%TypeTemplate* @"default:J.tt" to i8*), i8* null, i8* null, %TypeInfo* null, %ExtensionDef** null, i8* null, i8* null } #0
@"default:J<String>.ti" = internal global %TypeInfo { i8* null, i8 -127, i8 0, i16 0, i32 0, i8* null, i32 0, i8 1, i8 1, i16 0, i32* null, i8* bitcast (%TypeTemplate* @"default:J.tt" to i8*), i8* null, i8* null, %TypeInfo* null, %ExtensionDef** null, i8* null, i8* null } #0
@"default:A<T>_ed_default:J<T>.ft" = internal global [1 x i8*] [i8* bitcast (i64 (i8 addrspace(1)*, %TypeInfo*)* @impl_J to i8*)]
@"default:A<T>_ed_default:J<T>" = internal global %ExtensionDef { i32 1, i8 1, i8 0, i16 1, i8* bitcast (%TypeTemplate* @"default:A.tt" to i8*), i8* bitcast (%TypeInfo* @"default:J<Int64>.ti" to i8*), i8* null, i8* bitcast ([1 x i8*]* @"default:A<T>_ed_default:J<T>.ft" to i8*) }

; non-generic interface K: extend<T> A<T> <: K.
@"default:K.ti" = internal global %TypeInfo { i8* null, i8 -127, i8 0, i16 0, i32 0, i8* null, i32 0, i8 1, i8 0, i16 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* null, %ExtensionDef** null, i8* null, i8* null } #0
@"default:A<T>_ed_default:K.ft" = internal global [1 x i8*] [i8* bitcast (i64 (i8 addrspace(1)*, %TypeInfo*)* @impl_K to i8*)]
@"default:A<T>_ed_default:K" = internal global %ExtensionDef { i32 1, i8 1, i8 0, i16 1, i8* bitcast (%TypeTemplate* @"default:A.tt" to i8*), i8* bitcast (%TypeInfo* @"default:K.ti" to i8*), i8* null, i8* bitcast ([1 x i8*]* @"default:A<T>_ed_default:K.ft" to i8*) }

; non-generic interface L: extend<T> A<T> <: L where T <: ...
@"default:L.ti" = internal global %TypeInfo { i8* null, i8 -127, i8 0, i16 0, i32 0, i8* null, i32 0, i8 1, i8 0, i16 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* null, %ExtensionDef** null, i8* null, i8* null } #0
@"default:A<T>_ed_default:L.ft" = internal global [1 x i8*] [i8* bitcast (i64 (i8 addrspace(1)*, %TypeInfo*)* @impl_L to i8*)]
@"default:A<T>_ed_default:L" = internal global %ExtensionDef { i32 1, i8 1, i8 0, i16 1, i8* bitcast (%TypeTemplate* @"default:A.tt" to i8*), i8* bitcast (%TypeInfo* @"default:L.ti" to i8*), i8* bitcast (i1 (i32, %TypeInfo**)* @"default:A<T>_ed_default:L_wFn" to i8*), i8* bitcast ([1 x i8*]* @"default:A<T>_ed_default:L.ft" to i8*) }

; The def of I<T> is generic: the call on I<String> stays virtual.
; CHECK-LABEL: define i64 @generic_interface_fn(
; CHECK-NOT: @impl_
; CHECK: %fp = load i8*, i8** %slot
; CHECK-NEXT: %f = bitcast i8* %fp to
; CHECK-NEXT: %r = call i64 %f(
; CHECK-NOT: @impl_
; CHECK: ret i64 %r
define i64 @generic_interface_fn() {
  %obj = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @"default:A<Int64>.ti" to i8*), i32 8)
  %tip = bitcast i8 addrspace(1)* %obj to %TypeInfo* addrspace(1)*
  %ti = load %TypeInfo*, %TypeInfo* addrspace(1)* %tip, align 8
  %ti8 = bitcast %TypeInfo* %ti to i8*
  %mt = call i8* @CJ_MCC_GetMTable(i8* %ti8, i8* bitcast (%TypeInfo* @"default:I<String>.ti" to i8*))
  %slots = bitcast i8* %mt to i8**
  %slot = getelementptr i8*, i8** %slots, i32 0
  %fp = load i8*, i8** %slot, !FuncTable !0
  %f = bitcast i8* %fp to i64 (i8 addrspace(1)*, %TypeInfo*)*
  %r = call i64 %f(i8 addrspace(1)* %obj, %TypeInfo* %ti)
  ret i64 %r
}

; The def is for J<Int64>, the call is on J<String>: stays virtual.
; CHECK-LABEL: define i64 @other_interface_instance(
; CHECK-NOT: @impl_
; CHECK: %fp = load i8*, i8** %slot
; CHECK-NEXT: %f = bitcast i8* %fp to
; CHECK-NEXT: %r = call i64 %f(
; CHECK-NOT: @impl_
; CHECK: ret i64 %r
define i64 @other_interface_instance() {
  %obj = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @"default:A<Int64>.ti" to i8*), i32 8)
  %tip = bitcast i8 addrspace(1)* %obj to %TypeInfo* addrspace(1)*
  %ti = load %TypeInfo*, %TypeInfo* addrspace(1)* %tip, align 8
  %ti8 = bitcast %TypeInfo* %ti to i8*
  %mt = call i8* @CJ_MCC_GetMTable(i8* %ti8, i8* bitcast (%TypeInfo* @"default:J<String>.ti" to i8*))
  %slots = bitcast i8* %mt to i8**
  %slot = getelementptr i8*, i8** %slots, i32 0
  %fp = load i8*, i8** %slot, !FuncTable !0
  %f = bitcast i8* %fp to i64 (i8 addrspace(1)*, %TypeInfo*)*
  %r = call i64 %f(i8 addrspace(1)* %obj, %TypeInfo* %ti)
  ret i64 %r
}

; A where condition decides at runtime whether the def applies: stays virtual.
; CHECK-LABEL: define i64 @where_condition(
; CHECK-NOT: @impl_
; CHECK: %fp = load i8*, i8** %slot
; CHECK-NEXT: %f = bitcast i8* %fp to
; CHECK-NEXT: %r = call i64 %f(
; CHECK-NOT: @impl_
; CHECK: ret i64 %r
define i64 @where_condition() {
  %obj = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @"default:A<Int64>.ti" to i8*), i32 8)
  %tip = bitcast i8 addrspace(1)* %obj to %TypeInfo* addrspace(1)*
  %ti = load %TypeInfo*, %TypeInfo* addrspace(1)* %tip, align 8
  %ti8 = bitcast %TypeInfo* %ti to i8*
  %mt = call i8* @CJ_MCC_GetMTable(i8* %ti8, i8* bitcast (%TypeInfo* @"default:L.ti" to i8*))
  %slots = bitcast i8* %mt to i8**
  %slot = getelementptr i8*, i8** %slots, i32 0
  %fp = load i8*, i8** %slot, !FuncTable !0
  %f = bitcast i8* %fp to i64 (i8 addrspace(1)*, %TypeInfo*)*
  %r = call i64 %f(i8 addrspace(1)* %obj, %TypeInfo* %ti)
  ret i64 %r
}

; The def names exactly the called interface and has no where condition:
; still devirtualized.
; CHECK-LABEL: define i64 @concrete_interface(
; CHECK-NOT: %fp = load
; CHECK: [[F:%.*]] = bitcast i8* bitcast (i64 (i8 addrspace(1)*, %TypeInfo*)* @impl_K to i8*) to i64 (i8 addrspace(1)*, %TypeInfo*)*
; CHECK-NEXT: %r = call i64 [[F]](i8 addrspace(1)* %obj, %TypeInfo* %ti)
; CHECK: ret i64 %r
define i64 @concrete_interface() {
  %obj = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @"default:A<Int64>.ti" to i8*), i32 8)
  %tip = bitcast i8 addrspace(1)* %obj to %TypeInfo* addrspace(1)*
  %ti = load %TypeInfo*, %TypeInfo* addrspace(1)* %tip, align 8
  %ti8 = bitcast %TypeInfo* %ti to i8*
  %mt = call i8* @CJ_MCC_GetMTable(i8* %ti8, i8* bitcast (%TypeInfo* @"default:K.ti" to i8*))
  %slots = bitcast i8* %mt to i8**
  %slot = getelementptr i8*, i8** %slots, i32 0
  %fp = load i8*, i8** %slot, !FuncTable !0
  %f = bitcast i8* %fp to i64 (i8 addrspace(1)*, %TypeInfo*)*
  %r = call i64 %f(i8 addrspace(1)* %obj, %TypeInfo* %ti)
  ret i64 %r
}

define internal i64 @impl_I(i8 addrspace(1)* %this, %TypeInfo* %outerTI) {
  ret i64 1
}

define internal i64 @impl_J(i8 addrspace(1)* %this, %TypeInfo* %outerTI) {
  ret i64 2
}

define internal i64 @impl_K(i8 addrspace(1)* %this, %TypeInfo* %outerTI) {
  ret i64 3
}

define internal i64 @impl_L(i8 addrspace(1)* %this, %TypeInfo* %outerTI) {
  ret i64 4
}

define private i8* @"default:A<T>_ed_default:I<T>_iFn"(i32 %n, %TypeInfo** %args) {
  ret i8* null
}

define private i1 @"default:A<T>_ed_default:L_wFn"(i32 %n, %TypeInfo** %args) {
  ret i1 false
}

declare i8 addrspace(1)* @CJ_MCC_NewObject(i8*, i32)
declare i8* @CJ_MCC_GetMTable(i8*, i8*)

attributes #0 = { "CFileKlass" }

!0 = !{i64 0}
