// Types for the demo app's GreetingPlugin (Example/HybridWebDemo/Demos/Bridge/BridgeBasicsDemo.swift), added to the
// SDK's typings by declaration merging. A page project keeps a file like this next to its scripts; it is not part of
// the demo app's resources. JavaScript/type-tests compiles it, so it stays valid.
declare global {
  interface HybridWebMethodMap {
    'greeting.hello': { params: { name: string }; result: { text: string; count: number } };
    /** Emits `greeting.tick` once a second, from `from` down to 0, then answers. `from` is 1 to 10. */
    'greeting.countdown': { params: { from: number }; result: { ticks: number } };
    /** Answers after `seconds` (at most 10); with a shorter call timeout the call fails with `timeout`. */
    'greeting.wait': { params: { seconds: number }; result: { waited: number } };
    /** Always fails with `internal_error`. */
    'greeting.fail': { params: void; result: never };
  }
  interface HybridWebEventMap {
    'greeting.tick': { remaining: number };
  }
}
export {};
