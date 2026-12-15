; RUN: opt -mtriple=x86_64-unknown-linux-gnu -mcpu=skylake -O2 -S < %s | FileCheck %s --check-prefix=OPT
; RUN: opt -mtriple=x86_64-unknown-linux-gnu -mcpu=skylake -O2 < %s | llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -mcpu=skylake -O2 | FileCheck %s --check-prefix=ASM

; Regression test for SROA vector promotion under gc "cangjie" / "no-realign-stack":
; SROA promoting a { [4 x double], i64 }, align 8 slice to <4 x double> must NOT
; over-align the stack alloca to align 32 (exceeding natural 16B stack alignment),
; and codegen must never emit vmovaps/vmovapd/vmovdqa or dynamic stack realignment
; (andq $-32, %rsp). Normal functions without gc "cangjie" or "no-realign-stack"
; retain standard preferred alignment (positive control against over-capture).

target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

%S = type { [4 x double], i64 }

; OPT-LABEL: define <4 x double> @test_sroa_vec_no_overalign(
; OPT-NOT:   alloca <4 x double>, align 32
; OPT-NOT:   store volatile <4 x double> {{.*}}, align 32
; OPT-NOT:   load volatile <4 x double>, {{.*}}, align 32
; OPT:       alloca <4 x double>, align 16
; OPT:       store volatile <4 x double> {{.*}}, align 16
; OPT:       load volatile <4 x double>, {{.*}}, align 16

; ASM-LABEL: test_sroa_vec_no_overalign:
; ASM-NOT:   andq $-32, %rsp
; ASM-NOT:   vmovap{{[sd]}}
; ASM-NOT:   vmovdqa
; ASM:       vmovup{{[sd]}}

define <4 x double> @test_sroa_vec_no_overalign(<4 x double>* %in, i64 %tagv) gc "cangjie" {
entry:
  %s = alloca %S, align 8
  %v = load <4 x double>, <4 x double>* %in, align 8
  %arr = getelementptr inbounds %S, %S* %s, i32 0, i32 0
  %vecptr = bitcast [4 x double]* %arr to <4 x double>*
  store volatile <4 x double> %v, <4 x double>* %vecptr, align 8
  %tag = getelementptr inbounds %S, %S* %s, i32 0, i32 1
  store i64 %tagv, i64* %tag, align 8
  %res = load volatile <4 x double>, <4 x double>* %vecptr, align 8
  ret <4 x double> %res
}

; OPT-LABEL: define <4 x double> @test_sroa_vec_no_realign_attr(
; OPT-NOT:   alloca <4 x double>, align 32
; OPT:       alloca <4 x double>, align 16

; ASM-LABEL: test_sroa_vec_no_realign_attr:
; ASM-NOT:   andq $-32, %rsp
; ASM-NOT:   vmovap{{[sd]}}
; ASM-NOT:   vmovdqa
; ASM:       vmovup{{[sd]}}

define <4 x double> @test_sroa_vec_no_realign_attr(<4 x double>* %in, i64 %tagv) #0 {
entry:
  %s = alloca %S, align 8
  %v = load <4 x double>, <4 x double>* %in, align 8
  %arr = getelementptr inbounds %S, %S* %s, i32 0, i32 0
  %vecptr = bitcast [4 x double]* %arr to <4 x double>*
  store volatile <4 x double> %v, <4 x double>* %vecptr, align 8
  %tag = getelementptr inbounds %S, %S* %s, i32 0, i32 1
  store i64 %tagv, i64* %tag, align 8
  %res = load volatile <4 x double>, <4 x double>* %vecptr, align 8
  ret <4 x double> %res
}

; Positive control: normal function without gc "cangjie" or "no-realign-stack"
; still gets standard preferred vector alignment (align 32).
; OPT-LABEL: define <4 x double> @test_sroa_vec_normal_control(
; OPT:       alloca <4 x double>, align 32

define <4 x double> @test_sroa_vec_normal_control(<4 x double>* %in, i64 %tagv) {
entry:
  %s = alloca %S, align 8
  %v = load <4 x double>, <4 x double>* %in, align 8
  %arr = getelementptr inbounds %S, %S* %s, i32 0, i32 0
  %vecptr = bitcast [4 x double]* %arr to <4 x double>*
  store volatile <4 x double> %v, <4 x double>* %vecptr, align 8
  %tag = getelementptr inbounds %S, %S* %s, i32 0, i32 1
  store i64 %tagv, i64* %tag, align 8
  %res = load volatile <4 x double>, <4 x double>* %vecptr, align 8
  ret <4 x double> %res
}

attributes #0 = { "no-realign-stack" }
