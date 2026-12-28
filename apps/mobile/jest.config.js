/**
 * Jest configuration for @rallia/mobile
 */

module.exports = {
  displayName: '@rallia/mobile',
  testEnvironment: 'jsdom',
  rootDir: '.',

  transform: {
    '^.+\\.tsx?$': [
      'ts-jest',
      {
        isolatedModules: true,
        tsconfig: {
          jsx: 'react-jsx',
          esModuleInterop: true,
          allowSyntheticDefaultImports: true,
        },
      },
    ],
  },

  moduleNameMapper: {
    '^#/(.*)$': '<rootDir>/src/$1',
    '^react-native$': 'react-native-web',
  },

  testMatch: ['<rootDir>/src/**/*.{spec,test}.{ts,tsx}'],
  moduleFileExtensions: ['ts', 'tsx', 'js', 'jsx', 'json'],
};
