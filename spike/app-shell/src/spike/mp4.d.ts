export interface Mp4Sample { data: Uint8Array; key: boolean; pts: number; dts: number }
export function mp4(o: { width: number; height: number; timescale: number; frameDuration: number; avcC: Uint8Array | null; samples: Mp4Sample[] }): Uint8Array;
