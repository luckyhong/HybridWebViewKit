// Types for the demo app's GreetingPlugin (Example/HybridWebDemo/Demos/HybridDemo.swift), added to the SDK's
// typings by declaration merging. A page project keeps a file like this next to its scripts; it is not part of
// the demo app's resources. JavaScript/type-tests compiles it, so it stays valid.
declare global {
  interface HybridWebMethodMap {
    'greeting.hello': { params: { name: string }; result: { text: string; count: number } };
  }
  interface HybridWebEventMap {
    'greeting.changed': { count: number };
  }
}
export {};
