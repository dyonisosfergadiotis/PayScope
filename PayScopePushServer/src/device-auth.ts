import { verifyAttestation, verifyAssertion } from 'node-app-attest';
import { Buffer } from 'node:buffer';
import { X509Certificate } from 'node:crypto';
import cbor from 'cbor';

export type Identity = { publicKey: string; counter: number };
export function attest(keyId: string, challenge: string, encoded: string, team: string, bundle: string): Identity {
    if (encoded.length > 24000) throw new Error('Invalid attestation');
    const bytes = Buffer.from(encoded, 'base64');
    const decoded = cbor.decodeFirstSync(bytes);
    // The verifier checks signatures and the pinned Apple root; also require current certificates.
    if (!Array.isArray(decoded?.attStmt?.x5c) || decoded.attStmt.x5c.length !== 2) throw new Error('Invalid chain');
    const certificates = decoded.attStmt.x5c.map((der: Buffer) => new X509Certificate(der));
    for (const cert of certificates) {
        if (Date.parse(cert.validFrom) > Date.now() || Date.parse(cert.validTo) < Date.now()) throw new Error('Expired certificate');
    }
    if (certificates[0].ca || !certificates[1].ca) throw new Error('Invalid certificate roles');
    const result = verifyAttestation({ attestation: bytes, challenge, keyId, teamIdentifier: team,
        bundleIdentifier: bundle, allowDevelopmentEnvironment: false });
    return { publicKey: result.publicKey, counter: 0 };
}
export function assertion(identity: Identity, encoded: string, payload: string, team: string, bundle: string): number {
    if (!encoded || encoded.length > 8000) throw new Error('Invalid assertion');
    return verifyAssertion({ assertion: Buffer.from(encoded, 'base64'), payload, publicKey: identity.publicKey,
        signCount: identity.counter, teamIdentifier: team, bundleIdentifier: bundle }).signCount;
}
