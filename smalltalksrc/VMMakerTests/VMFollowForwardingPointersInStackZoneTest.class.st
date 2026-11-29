"
I test followForwardingPointersInStackZone:, which follows the forwarders in the stack zone after a become.
"
Class {
	#name : 'VMFollowForwardingPointersInStackZoneTest',
	#superclass : 'VMPrimitiveCallAbstractTest',
	#pools : [
		'VMSpurObjectRepresentationConstants'
	],
	#category : 'VMMakerTests-JitTests',
	#package : 'VMMakerTests',
	#tag : 'JitTests'
}

{ #category : 'methods under test' }
VMFollowForwardingPointersInStackZoneTest >> methodReturningNil [

	^ nil
]

{ #category : 'tests' }
VMFollowForwardingPointersInStackZoneTest >> testFollowingAMovedMethodKeepsAMachineCodeInstructionPointer [
	"When the interpreter runs a primitive for machine code, instructionPointer is the machine
	 code return pc, and method is the last method the interpreter ran. Moving that method
	 must not move the pc."

	| oldMethod newMethod machineCodePC |
	self createBaseFrame.
	oldMethod := self createMethodOopFromHostMethod: (self findMethod: #methodReturningNil).
	newMethod := self createMethodOopFromHostMethod: (self findMethod: #methodReturningNil).
	machineCodePC := cogit methodZoneBase + 16r40.
	interpreter method: oldMethod.
	interpreter instructionPointer: machineCodePC.
	memory forward: oldMethod to: newMethod.

	interpreter followForwardingPointersInStackZone: BecameCompiledMethodFlag.

	self assert: interpreter method equals: newMethod.
	self assert: interpreter instructionPointer equals: machineCodePC
]

{ #category : 'tests' }
VMFollowForwardingPointersInStackZoneTest >> testFollowingAMovedMethodMovesABytecodeInstructionPointer [

	| oldMethod newMethod offset |
	self createBaseFrame.
	oldMethod := self createMethodOopFromHostMethod: (self findMethod: #methodReturningNil).
	newMethod := self createMethodOopFromHostMethod: (self findMethod: #methodReturningNil).
	offset := (memory lastPointerOf: oldMethod) + 1.
	interpreter method: oldMethod.
	interpreter instructionPointer: oldMethod + offset.
	memory forward: oldMethod to: newMethod.

	interpreter followForwardingPointersInStackZone: BecameCompiledMethodFlag.

	self assert: interpreter method equals: newMethod.
	self assert: interpreter instructionPointer equals: newMethod + offset
]
