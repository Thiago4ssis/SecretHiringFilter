// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * SecretHiringFilter (Zama FHEVM)
 *
 * Goal:
 *  - Employer posts *encrypted* job requirements per jobId (rules stay hidden on-chain).
 *  - Candidate submits *encrypted* resume metrics for a specific jobId.
 *  - Contract evaluates privately and stores an encrypted verdict: 1 = PASS (invite), 0 = FAIL.
 *  - Only the employer (job owner) and the candidate can decrypt the verdict (userDecrypt).
 *
 * Metrics & Rules (all uint16 domain for uniformity):
 *   [0] yearsExperience      — candidateYears >= minYears
 *   [1] maxGapMonths         — candidateGapMonths <= maxGapMonths
 *   [2] skillsScore          — candidateSkills >= minSkills
 *   [3] educationLevel       — candidateEdu >= minEdu   (encode e.g. 0=None,1=HS,2=Bachelor,3=Master,4=PhD)
 *
 * Storage:
 *   - Job rules per jobId (owner, encrypted thresholds).
 *   - Encrypted verdict per applicationId (bytes32).
 *
 * Notes:
 *   - Uses only @fhevm/solidity/lib/FHE.sol and SepoliaConfig.
 *   - FHE ops only in state-changing functions.
 *   - Arrays in external funcs are fixed-size with `calldata` to satisfy ABI & avoid memory copies.
 */

import {
    FHE,
    ebool,
    euint16,
    externalEuint16
} from "@fhevm/solidity/lib/FHE.sol";

import { ZamaEthereumConfig } from "@fhevm/solidity/config/ZamaConfig.sol";

contract SecretHiringFilter is ZamaEthereumConfig {
    /* ─────────────────────────── Ownership ─────────────────────────── */

    address public owner; // contract owner (can be different from job owners)

    modifier onlyOwner() { require(msg.sender == owner, "Not owner"); _; }

    constructor() {
        owner = msg.sender;
    }

    function transferOwnership(address newOwner) external onlyOwner {
        require(newOwner != address(0), "Zero owner");
        owner = newOwner;
    }

    function version() external pure returns (string memory) {
        return "SecretHiringFilter/1.0.0";
    }

    /* ─────────────────────────── Jobs (rules) ─────────────────────────── */

    struct JobRules {
        bool exists;
        address employer;     // job owner (can decrypt verdicts)
        // thresholds (all euint16 to simplify encoding and API)
        euint16 r0_minYears;      // candidateYears >= r0_minYears
        euint16 r1_maxGapMonths;  // candidateGapMonths <= r1_maxGapMonths
        euint16 r2_minSkills;     // candidateSkills >= r2_minSkills
        euint16 r3_minEdu;        // candidateEdu >= r3_minEdu
    }

    mapping(uint256 => JobRules) private _jobs;

    /// @notice Bytes32 handles of the encrypted rules for off-chain audit (optional).
    event JobRulesUpdated(
        uint256 indexed jobId,
        address indexed employer,
        bytes32 r0_minYearsH,
        bytes32 r1_maxGapMonthsH,
        bytes32 r2_minSkillsH,
        bytes32 r3_minEduH
    );

    /// @notice Create or update encrypted rules for a job (single proof batch).
    /// @param jobId   Identifier for the job.
    /// @param ruleExt Encrypted thresholds [minYears, maxGapMonths, minSkills, minEdu] (uint16 each).
    /// @param proof   Relayer attestation for this batch.
    function upsertJobRulesEncrypted(
        uint256 jobId,
        externalEuint16[4] calldata ruleExt,
        bytes calldata proof
    ) external {
        require(jobId != 0, "Bad jobId");

        // Deserialize with the shared proof
        euint16 r0 = FHE.fromExternal(ruleExt[0], proof);
        euint16 r1 = FHE.fromExternal(ruleExt[1], proof);
        euint16 r2 = FHE.fromExternal(ruleExt[2], proof);
        euint16 r3 = FHE.fromExternal(ruleExt[3], proof);

        // Allow contract to reuse across txs
        FHE.allowThis(r0);
        FHE.allowThis(r1);
        FHE.allowThis(r2);
        FHE.allowThis(r3);

        JobRules storage J = _jobs[jobId];
        if (!J.exists) {
            J.exists = true;
            J.employer = msg.sender;
        } else {
            // If job already exists, only the current employer may update
            require(msg.sender == J.employer, "Not job employer");
        }

        J.r0_minYears     = r0;
        J.r1_maxGapMonths = r1;
        J.r2_minSkills    = r2;
        J.r3_minEdu       = r3;

        emit JobRulesUpdated(
            jobId,
            J.employer,
            FHE.toBytes32(J.r0_minYears),
            FHE.toBytes32(J.r1_maxGapMonths),
            FHE.toBytes32(J.r2_minSkills),
            FHE.toBytes32(J.r3_minEdu)
        );
    }

    /// @notice Optionally expose bytes32 handles of job rules for auditing (still encrypted).
    function getJobRuleHandles(uint256 jobId)
        external
        view
        returns (bytes32, bytes32, bytes32, bytes32, address employer)
    {
        JobRules storage J = _jobs[jobId];
        require(J.exists, "No job");
        return (
            FHE.toBytes32(J.r0_minYears),
            FHE.toBytes32(J.r1_maxGapMonths),
            FHE.toBytes32(J.r2_minSkills),
            FHE.toBytes32(J.r3_minEdu),
            J.employer
        );
    }

    /// @notice (Optional) Mark this job's rules as publicly decryptable (demo/audit).
    function makeJobRulesPublic(uint256 jobId) external {
        JobRules storage J = _jobs[jobId];
        require(J.exists, "No job");
        require(msg.sender == J.employer || msg.sender == owner, "No permission");
        FHE.makePubliclyDecryptable(J.r0_minYears);
        FHE.makePubliclyDecryptable(J.r1_maxGapMonths);
        FHE.makePubliclyDecryptable(J.r2_minSkills);
        FHE.makePubliclyDecryptable(J.r3_minEdu);
    }

    /* ───────────────────────── Applications (verdicts) ─────────────────────── */

    struct Application {
        bool exists;
        ebool passCt; // 1 = PASS (invite), 0 = FAIL
        uint256 jobId;
        address candidate;
    }

    mapping(bytes32 => Application) private _apps; // key: applicationId

    event ApplicationScored(
        uint256 indexed jobId,
        bytes32 indexed applicationId,
        address indexed candidate,
        bytes32 verdictHandle
    );

    /* ───────────────────────── Internal: compute ───────────────────────── */

    /// @dev Separate function reduces local variables in main flow (avoids stack-too-deep).
    function _computeMatch(
        euint16 candYears,
        euint16 candGap,
        euint16 candSkills,
        euint16 candEdu,
        JobRules storage J
    ) internal returns (ebool) {
        // candidateYears >= minYears
        ebool cYears = FHE.ge(candYears, J.r0_minYears);
        // candidateGapMonths <= maxGapMonths
        ebool cGap   = FHE.le(candGap,   J.r1_maxGapMonths);
        // candidateSkills >= minSkills
        ebool cSkill = FHE.ge(candSkills, J.r2_minSkills);
        // candidateEdu >= minEdu
        ebool cEdu   = FHE.ge(candEdu,   J.r3_minEdu);

        ebool and1 = FHE.and(cYears, cGap);
        ebool and2 = FHE.and(cSkill, cEdu);
        return FHE.and(and1, and2);
    }

    /* ─────────────────────────── Core flow ─────────────────────────── */

    /**
     * @notice Candidate submits encrypted resume metrics for a specific job.
     * @param jobId        Target job.
     * @param applicationId Client-defined unique id (e.g., keccak256(name|salt)).
     * @param metricsExt   Encrypted metrics [years, gapMonths, skillsScore, eduLevel] (uint16).
     * @param proof        Relayer attestation for the batch.
     *
     * Decryption rights:
     *  - granted to msg.sender (candidate) and to the job's employer.
     */
    function applyAndCheck(
        uint256 jobId,
        bytes32 applicationId,
        externalEuint16[4] calldata metricsExt,
        bytes calldata proof
    ) external returns (ebool verdictCt) {
        JobRules storage J = _jobs[jobId];
        require(J.exists, "No job");
        require(!_apps[applicationId].exists, "Application exists");

        // Deserialize candidate inputs (shared proof)
        euint16 candYears  = FHE.fromExternal(metricsExt[0], proof);
        euint16 candGap    = FHE.fromExternal(metricsExt[1], proof);
        euint16 candSkills = FHE.fromExternal(metricsExt[2], proof);
        euint16 candEdu    = FHE.fromExternal(metricsExt[3], proof);

        // Compute encrypted verdict
        ebool pass = _computeMatch(candYears, candGap, candSkills, candEdu, J);

        // ACL: allow decrypt for candidate and employer; allow contract reuse
        FHE.allow(pass, msg.sender);
        FHE.allow(pass, J.employer);
        FHE.allowThis(pass);

        // Store
        _apps[applicationId].exists    = true;
        _apps[applicationId].passCt    = pass;
        _apps[applicationId].jobId     = jobId;
        _apps[applicationId].candidate = msg.sender;

        emit ApplicationScored(jobId, applicationId, msg.sender, FHE.toBytes32(pass));
        return pass;
    }

    /// @notice Returns the encrypted verdict handle (0x0 if unknown).
    function getVerdictHandle(bytes32 applicationId) external view returns (bytes32) {
        Application storage A = _apps[applicationId];
        if (!A.exists) return bytes32(0);
        return FHE.toBytes32(A.passCt);
    }

    /// @notice (Optional) Make an application's verdict publicly decryptable (demo/audit).
    function makeVerdictPublic(bytes32 applicationId) external {
        Application storage A = _apps[applicationId];
        require(A.exists, "No app");
        // Employer of the job or contract owner can make public
        JobRules storage J = _jobs[A.jobId];
        require(msg.sender == J.employer || msg.sender == owner, "No permission");
        FHE.makePubliclyDecryptable(A.passCt);
    }

    /// @notice Quick getters (non-FHE) for integration/debug.
    function jobEmployer(uint256 jobId) external view returns (address) {
        JobRules storage J = _jobs[jobId];
        require(J.exists, "No job");
        return J.employer;
    }

    function applicationInfo(bytes32 applicationId) external view returns (bool exists, uint256 jobId, address candidate) {
        Application storage A = _apps[applicationId];
        return (A.exists, A.jobId, A.candidate);
    }
}
