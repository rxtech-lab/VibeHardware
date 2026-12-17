/** @type {import('next').NextConfig} */
const nextConfig = process.env.WORKERS_CI === "1" ? { output: "export" } : {};

export default nextConfig;
