// The default particle shading, shared: the colour picked from the layer's
// colours, with the shape's coverage. A particle type that includes this
// defines only its shape:
//   fn particle_coverage(q: Particle) -> f32      // 0..1
// A type whose particles have their own colours (sprites) leaves this file
// out and defines particle_shade itself. Defining both, or neither, fails to
// compile, so a mistake can't go unnoticed.

fn particle_shade(q: Particle, lab: vec3f) -> vec4f { return vec4f(lab, particle_coverage(q)); }
