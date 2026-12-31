// release-zip creates small archives without normalizing their member names.
package main

import (
	"archive/zip"
	"fmt"
	"log"
	"os"
)

func archive(args []string) error {
	if len(args) < 3 || len(args)%2 == 0 {
		return fmt.Errorf("usage: release-zip OUTPUT MEMBER FILE [MEMBER FILE ...]")
	}
	output, err := os.Create(args[0])
	if err != nil {
		return err
	}
	defer output.Close()
	writer := zip.NewWriter(output)
	for index := 1; index < len(args); index += 2 {
		data, err := os.ReadFile(args[index+1])
		if err != nil {
			return err
		}
		member, err := writer.Create(args[index])
		if err != nil {
			return err
		}
		if _, err := member.Write(data); err != nil {
			return err
		}
	}
	return writer.Close()
}

func main() {
	if err := archive(os.Args[1:]); err != nil {
		log.Fatal(err)
	}
}
